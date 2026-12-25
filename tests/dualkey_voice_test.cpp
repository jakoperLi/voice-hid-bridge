#include "../esp32-firmware/m5stack-dualkey-voice/voice.h"
#include <algorithm>
#include <cassert>
#include <fstream>
#include <iostream>
#include <tuple>

using namespace voice;
struct USB {
  uint32_t time = 0;
  bool fail = false, caps = false;
  std::vector<std::tuple<uint32_t,uint8_t,uint8_t>> reports;
  bool send(uint8_t m, uint8_t k) {
    if (fail) { fail = false; return false; }
    reports.emplace_back(time,m,k); return true;
  }
  bool capsLock() const { return caps; }
  uint32_t now() const { return time; }
  int keys(uint8_t usage) const {
    return std::count_if(reports.begin(), reports.end(), [usage](auto r) { return std::get<2>(r)==usage; });
  }
};
struct Rig {
  Controller c; USB usb; Position position=Center; bool a=false,b=false,online=true;
  explicit Rig(Mode m) { c.restoreMode(m); step(160); c.connected(true); c.setAuth(true); }
  void step(uint32_t ms) { while (ms--) { ++usb.time; c.tick(usb.time,position,a,b,online,usb); } }
  void press(unsigned ms) { b=true; step(ms); b=false; step(45); }
  Result tx(std::vector<uint8_t> f) { return c.input(f.data(),f.size(),usb.time,usb.caps); }
  uint32_t job() { const auto s=c.status(usb.time,true); return readLE(s.data()+6,4); }
  std::vector<uint8_t> packet(Op op, uint32_t id, size_t n=6) {
    std::vector<uint8_t> f(n); f[0]=op; f[1]=1; writeLE(f.data()+2,id,4); return f;
  }
  void configure(bool on) { assert(tx({Configure,1,uint8_t(on)})==Okay); }
  void start() {
    if (c.mode() == Hold) { b=true; step(400); }
    else press(100);
    assert(c.stage()==Starting && job()); assert(tx(packet(RecordAck,job()))==Okay);
    assert(c.stage()==Recording);
  }
  void stop(bool submit=false) {
    if (c.mode()==Hold) { b=false; step(40); }
    else press(submit?780:100);
    assert(c.stage()==Finalizing);
  }
  Result text(const std::string& text, uint32_t id, bool badcrc=false, uint8_t strategy=1, uint8_t speed=0, uint32_t parent=0) {
    auto f=packet(parent ? BeginPart : Begin,id,parent ? 18 : 14);
    if (parent) writeLE(f.data()+14,parent,4); writeLE(f.data()+6,uint32_t(text.size()),2);
    writeLE(f.data()+8,crc32((const uint8_t*)text.data(),text.size()) ^ badcrc,4); f[12]=strategy; f[13]=speed;
    const auto start=tx(f); if (start!=Okay) return start;
    for (size_t i=0;i<text.size();i+=12) {
      auto p=packet(Chunk,id,8); writeLE(p.data()+6,uint32_t(i),2);
      p.insert(p.end(),text.begin()+i,text.begin()+std::min(i+12,text.size()));
      const auto r=tx(p); if (r!=Okay) return r;
    }
    return tx(packet(End,id));
  }
  void from(const char* path) {
    std::ifstream in(path); assert(in);
    size_t count=0;
    for (std::string line; std::getline(in,line); ++count) {
      assert(line.size()>=12 && line.size()<=40 && line.size()%2==0);
      std::vector<uint8_t> f;
      for (size_t i=0;i<line.size();i+=2) f.push_back(uint8_t(std::stoul(line.substr(i,2),nullptr,16)));
      assert(readLE(f.data()+2,4)==job()); assert(tx(f)==Okay); step(1);
    }
    assert(count>=3 && c.stage()==Typing);
  }
};

int main(int argc,char** argv) {
  for (auto mode : {Hold,Toggle}) {
    Rig h(mode); h.configure(true); h.start();
    const auto parent=h.job();
    assert(h.tx({ProbeParts,1})==Okay);
    assert(h.text("a",0x80000001,false,1,0,parent+1)==BadState);
    assert(h.text("a",0x80000001,false,1,0,parent)==Okay);
    assert(h.text("a",0x80000002,false,1,0,parent)==BadState);
    h.step(200);
    assert(h.c.stage()==Recording && h.job()==parent && h.usb.keys(4)==1);
    assert(h.text("a",0x80000001,false,1,0,parent)==BadState);
    assert(h.text("中文",0x80000002,false,1,0,parent)==Okay);
    h.stop(); h.step(2500);
    assert(h.c.stage()==Finalizing && h.job()==parent);
    assert(h.text("b",0x80000003,false,1,0,parent)==Okay);
    h.step(200);
    assert(h.tx(h.packet(Skip,parent,7))==Okay);
    assert(h.c.stage()==Idle && h.usb.keys(kEnter)==0 && h.usb.keys(5)==1);
  }
  if (argc==3 && std::string(argv[1])=="--typing-fixture") {
    Rig h(Hold); h.start(); h.stop(); h.from(argv[2]); h.step(25000);
    assert(h.c.stage()==Idle && h.c.draft() && h.usb.keys(kEnter)==0);
    for (auto [t,m,k]:h.usb.reports) std::cout<<t<<' '<<int(m)<<' '<<int(k)<<'\n';
    return 0;
  }
  if (argc==2 && std::string(argv[1])=="--erase-fixture") {
    Rig h(Hold);
    assert(h.text("123456789",0x80000001u)==Okay);
    h.step(1200);
    h.a=true; h.step(630); h.a=false; h.step(550);
    assert(h.usb.keys(kBackspace)==4 && h.usb.keys(kEnter)==0);
    for (auto [t,m,k]:h.usb.reports) std::cout<<t<<' '<<int(m)<<' '<<int(k)<<'\n';
    return 0;
  }
  if (argc==2 && std::string(argv[1])=="--lights-fixture") {
    Rig r(Toggle);
    Palette p;
    p.colors[ToggleLight-1]=rgb5(5,24,27);
    p.colors[UsbLight-1]=rgb5(31,5,0);
    const auto print=[](const std::array<uint8_t,kPacket>& packet) {
      for (size_t i=0; i<packet.size(); ++i) std::cout<<(i ? " " : "")<<int(packet[i]);
      std::cout<<'\n';
    };
    print(p.snapshot(r.c.lights(r.usb.time)));
    for (uint8_t page=0; page<kPalettePages; ++page) {
      const uint8_t msg[]{ReadLights,uint8_t(page+1),page};
      const auto result=r.c.requestPalettePage(msg,sizeof(msg));
      assert(result==Okay);
      r.c.ack(msg[1],result); r.c.palettePage(page);
      print(r.c.statusWithPalette(r.usb.time,true,p));
    }
    Bindings map;
    const auto slot = Bindings::offset(RightReserved,1);
    map.packed[slot] = Voice;
    writeLE(map.packed.data()+slot+1,rgb5(3,13,23),2);
    r.c.restoreBindings(map);
    for (uint8_t page=0; page<kPalettePages; ++page) {
      const uint8_t msg[]{ReadBindings,uint8_t(page+6),page};
      const auto result=r.c.requestPage(msg,sizeof(msg),ReadBindings);
      assert(result==Okay);
      r.c.ack(msg[1],result); r.c.bindingsPage(page);
      print(r.c.statusWithPalette(r.usb.time,true,p));
    }
    const auto shortcutSlot = Bindings::offset(LeftConfig,1);
    const auto chord = Bindings::shortcutOffset(shortcutSlot);
    map.packed[shortcutSlot] = Shortcut;
    map.packed[chord] = bridge::kCtrl | bridge::kShift;
    map.packed[chord+1] = 0x0e; // K
    r.c.restoreBindings(map);
    for (uint8_t page=0; page<Bindings::kPages; ++page) {
      const uint8_t msg[]{ReadShortcutBindings,uint8_t(page+11),page};
      const auto result=r.c.requestPage(msg,sizeof(msg),ReadShortcutBindings);
      assert(result==Okay);
      r.c.ack(msg[1],result); r.c.bindingsPage(page,ReadShortcutBindings);
      print(r.c.statusWithPalette(r.usb.time,true,p));
    }
    assert(r.usb.keys(kEnter)==0 && r.c.stage()==Idle);
    return 0;
  }
  if (argc==4) {
    const auto mode = std::string(argv[1]) == "toggle" ? Toggle : Hold;
    Rig h(mode); h.configure(true); h.start(); h.stop(); h.from(argv[2]); h.step(24000);
    assert(h.c.stage()==Idle && h.c.draft() && h.usb.keys(kEnter)==0);
    h.start(); h.stop(mode==Toggle); h.from(argv[3]); h.step(24000);
    if (mode==Hold) { assert(h.usb.keys(kEnter)==0); h.press(100); h.step(160); }
    assert(h.usb.keys(kEnter)==1 && !h.c.draft());
    for (auto [t,m,k]:h.usb.reports) std::cout<<t<<' '<<int(m)<<' '<<int(k)<<'\n';
    return 0;
  }
  Rig probe(Hold);
  probe.c.setAuth(false);
  assert(probe.tx({ProbeFastTyping,1})==Denied);
  probe.c.setAuth(true);
  const auto probeReports = probe.usb.reports.size();
  assert(probe.tx({ProbeFastTyping,0})==BadFrame && probe.tx({ProbeFastTyping,1,1})==BadFrame);
  assert(probe.tx({ProbeFastTyping,1})==Okay && probe.c.stage()==Idle);
  assert(probe.usb.reports.size()==probeReports && !probe.c.draft());
  assert(probe.text("中Aa!!",0x80000001u,false,1,kFastUnicodeSpeed+1)==BadFrame);
  assert(probe.c.stage()==Idle && probe.usb.reports.size()==probeReports);
  const auto keyTrace = [](uint8_t speed) {
    Rig r(Hold);
    r.usb.reports.clear();
    assert(r.text("中Aa!!",0x80000001u,false,1,speed)==Okay);
    r.step(1500);
    assert(r.c.stage()==Idle && r.c.draft() && r.usb.keys(kEnter)==0);
    return r.usb.reports;
  };
  const auto fast = keyTrace(kFastUnicodeSpeed), legacy = keyTrace(2);
  assert(fast.size()==20 && legacy.size()==fast.size());
  for (size_t i=0; i<fast.size(); ++i) {
    assert(std::get<1>(fast[i])==std::get<1>(legacy[i]) && std::get<2>(fast[i])==std::get<2>(legacy[i]));
  }
  const auto delayBetween = [](const auto& events, size_t from, size_t to) {
    return std::get<0>(events[to]) - std::get<0>(events[from]);
  };
  assert(delayBetween(fast,1,2)==30 && delayBetween(legacy,1,2)==210);
  assert(delayBetween(fast,11,12)==30 && delayBetween(legacy,11,12)==110);

  Rig abortFast(Hold);
  abortFast.usb.reports.clear();
  assert(abortFast.text("中文",0x80000001u,false,1,kFastUnicodeSpeed)==Okay);
  abortFast.step(1);  // Cancel while the Unicode-start chord is held.
  assert(abortFast.usb.reports.size()==1 && std::get<1>(abortFast.usb.reports.back())==(bridge::kCtrl|bridge::kShift));
  assert(abortFast.tx(abortFast.packet(Cancel,0))==Okay);
  abortFast.step(600);
  assert(abortFast.usb.reports.size()==2 && std::get<1>(abortFast.usb.reports.back())==0 &&
         std::get<2>(abortFast.usb.reports.back())==0 && !abortFast.c.draft());

  Rig h(Hold); h.configure(true); h.press(100); assert(h.usb.keys(kEnter)==0);
  h.start(); h.stop(); const auto id=h.job();
  assert(h.text("中 Scala",id)==Okay); h.step(3200);
  assert(h.c.draft() && h.usb.keys(0x18)==1 && h.usb.keys(kEnter)==0);
  assert(h.text("duplicate",id)==BadState);
  h.press(245); h.step(150); assert(h.usb.keys(kEnter)==0 && h.c.draft());
  h.press(90); h.step(260); h.press(90); h.step(260);
  assert(h.usb.keys(kEnter)==1 && !h.c.draft());
  h.usb.reports.clear();
  h.a=true; h.step(30);
  assert(h.usb.reports.size()==1 && std::get<2>(h.usb.reports.front())==kBackspace);
  const auto firstErase=std::get<0>(h.usb.reports.front());
  h.step(firstErase+kBackspaceInitialRepeatMS-1-h.usb.time);
  assert(h.usb.reports.size()==2 && std::get<2>(h.usb.reports.back())==0);
  h.step(1+3*kBackspaceRepeatPeriodMS);
  assert(h.usb.keys(kBackspace)==5 && h.usb.reports.size()==9);
  h.a=false; h.step(1); assert(h.usb.reports.size()==10);
  for (size_t i=0; i<h.usb.reports.size(); ++i) {
    assert(std::get<1>(h.usb.reports[i])==0 && std::get<2>(h.usb.reports[i])==(i%2 ? 0 : kBackspace));
  }
  h.step(600); assert(h.usb.reports.size()==10);

  Rig paused(Hold);
  paused.a=true; paused.step(120);  // Release during the initial gap; no pending press may escape.
  paused.a=false; paused.step(600);
  assert(paused.usb.keys(kBackspace)==1 && std::get<2>(paused.usb.reports.back())==0);
  paused.a=true; paused.step(30);
  paused.online=false; paused.step(600);
  paused.online=true; paused.step(600);
  assert(paused.usb.keys(kBackspace)==2 && std::get<2>(paused.usb.reports.back())==0);
  paused.a=false; paused.step(50); paused.a=true; paused.step(75); paused.a=false; paused.step(50);
  assert(paused.usb.keys(kBackspace)==3 && std::get<2>(paused.usb.reports.back())==0);

  Rig t(Toggle); t.configure(true); t.start(); t.position=LeftConfig; t.step(200);
  assert(t.c.mode()==Toggle); t.press(770); assert(t.c.stage()==Finalizing && t.c.mode()==Toggle);
  assert(t.text("Test",t.job())==Okay); t.step(1200);
  assert(t.c.mode()==Configuration && t.usb.keys(kEnter)==1 && !t.c.draft());
  assert(!t.c.pairOpen(t.usb.time) && t.c.preferredMode()==Toggle);
  t.press(780); assert(!t.c.pairOpen(t.usb.time) && t.c.preferredMode()==Toggle);
  t.press(2000); assert(t.c.pairOpen(t.usb.time) && t.c.preferredMode()==Toggle);
  t.c.enrolled(); assert(!t.c.pairOpen(t.usb.time)); t.press(410);
  assert(t.c.stage()==Idle && t.c.preferredMode()==Hold);
  t.press(100); assert(t.c.preferredMode()==Toggle && !t.c.pairOpen(t.usb.time));
  t.position=Center; t.step(150); t.start(); t.stop(true); assert(t.text("wrong CRC",t.job(),true)==BadFrame);
  t.step(1000); assert(!t.c.draft() && t.usb.keys(kEnter)==1);
  t.configure(true); t.start(); t.stop(true); assert(t.text("before cancel",t.job())==Okay);
  t.step(30); t.a=true; t.step(200); t.a=false; t.step(1400);
  assert(t.usb.keys(kEnter)==1 && !t.c.draft() && t.usb.keys(kBackspace)==0);
  t.a=true; t.step(50); t.a=false; t.step(50); assert(t.usb.keys(kBackspace)==1);

  Rig d(Toggle); d.configure(true); d.start(); d.stop(true); assert(d.text("after disconnect",d.job())==Okay);
  d.step(30); d.c.connected(false); d.step(1200); d.c.connected(true); d.c.setAuth(true); d.step(300);
  assert(d.usb.keys(kEnter)==0 && !d.c.draft() && d.c.stage()==Idle);
  assert(d.text("\xc0\x80",0x80000001)==Encoding);
  assert(d.text("a\nb",0x80000002)==Encoding);
  assert(d.text("中",0x80000003,false,0)==Encoding);
  assert(d.text("中文",0x80000004)==Okay); d.step(1650);
  assert(d.c.draft() && d.usb.keys(kEnter)==0); assert(d.text("replay",0x80000004)==BadState);

  Rig reopen(Toggle); reopen.configure(true); reopen.start(); reopen.stop(true);
  assert(reopen.text("old in-flight job",reopen.job())==Okay);
  reopen.step(30); reopen.c.newHostSession(); reopen.step(1200);
  assert(reopen.c.authorized() && reopen.c.stage()==Idle && reopen.usb.keys(kEnter)==0 && !reopen.c.draft());
  assert(std::get<2>(reopen.usb.reports.back())==0);
  constexpr uint32_t manualJob = 0x80000001u;
  assert(reopen.text("old manual",manualJob)==Okay); reopen.step(800);
  assert(reopen.text("same-session replay",manualJob)==BadState);
  reopen.c.newHostSession(); reopen.step(200);
  assert(!(reopen.c.status(reopen.usb.time,true)[3] & 32));
  assert(reopen.text("new app instance",manualJob)==Okay);

  BLELease lease;
  lease.start(0xfffffff0u); lease.touch(19000u);
  assert(lease.expired(26000u,false) && !lease.expired(26000u,true));
  assert(!lease.expired(43999u,true) && lease.expired(44000u,true));

  Rig keepAlive(Toggle);
  keepAlive.c.setAuth(false);
  assert(keepAlive.tx({Heartbeat,1})==Denied);
  keepAlive.c.setAuth(true);
  assert(keepAlive.tx({Heartbeat,0})==BadFrame && keepAlive.tx({Heartbeat,1,0})==BadFrame);
  keepAlive.configure(true);
  keepAlive.start();
  const auto started = keepAlive.c.status(keepAlive.usb.time,true);
  const auto reportsBefore = keepAlive.usb.reports.size();
  lease.start(keepAlive.usb.time);
  for (uint8_t seq=1; seq<=5; ++seq) {
    keepAlive.step(8000);
    assert(!lease.expired(keepAlive.usb.time,true));
    assert(keepAlive.tx({Heartbeat,seq})==Okay);
    lease.touch(keepAlive.usb.time);
    assert(keepAlive.c.status(keepAlive.usb.time,true)==started);
  }
  keepAlive.stop();
  const auto finalizing = keepAlive.c.status(keepAlive.usb.time,true);
  keepAlive.step(8000);
  assert(keepAlive.tx({Heartbeat,6})==Okay);
  assert(keepAlive.c.status(keepAlive.usb.time,true)==finalizing && keepAlive.usb.reports.size()==reportsBefore);
  lease.touch(keepAlive.usb.time);
  keepAlive.step(25000);
  assert(lease.expired(keepAlive.usb.time,true));

  Rig mapped(Toggle);
  Bindings map;
  auto bind=[&](Position pos, size_t pixel, Action action, uint16_t color) {
    const auto at=Bindings::offset(pos,pixel);
    map.packed[at]=action; writeLE(map.packed.data()+at+1,color,2);
  };
  bind(LeftConfig,0,Unassigned,kDefaultBindingColor);
  bind(LeftConfig,1,SwitchAndPair,rgb5(9,6,28));
  bind(RightReserved,0,SingleErase,rgb5(30,8,1));
  bind(RightReserved,1,Voice,rgb5(1,8,28));
  std::array<uint8_t,kPacket> request{SetBindings,1};
  std::memcpy(request.data()+2,map.packed.data(),Bindings::kLayoutBytes);
  bool saveOK=false;
  Bindings persistedMap;
  auto storeMap=[&] {
    return mapped.c.configureBindings(request.data(),request.size(),mapped.a || mapped.b,[&](auto data) {
      return saveOK && persistedMap.read(data.data(),data.size());
    });
  };
  mapped.position=LeftConfig; mapped.step(180);
  assert(mapped.c.action(0)==SwitchAndPair && mapped.c.action(1)==Unassigned);
  assert(storeMap()==StorageError && mapped.c.action(0)==SwitchAndPair);
  saveOK=true; mapped.b=true; assert(storeMap()==BadState); mapped.b=false;
  assert(storeMap()==Okay);
  assert(mapped.c.action(0)==Unassigned && mapped.c.action(1)==SwitchAndPair);
  Palette mapColors;
  assert(mapped.c.lampColor(0,HoldLight,mapColors)==0 && mapped.c.lampColor(1,HoldLight,mapColors)==rgb5(9,6,28));
  mapped.step(25); mapped.press(100);
  assert(mapped.c.preferredMode()==Toggle); // The old Key2 action is gone.
  mapped.a=true; mapped.step(100); mapped.a=false; mapped.step(40);
  assert(mapped.c.preferredMode()==Hold);
  mapped.a=mapped.b=true; mapped.step(2001); mapped.a=mapped.b=false; mapped.step(40);
  assert(mapped.c.pairOpen(mapped.usb.time));
  mapped.c.restoreMode(Toggle);
  mapped.position=RightReserved; mapped.step(180);
  assert(!mapped.c.pairOpen(mapped.usb.time));
  mapped.press(100);
  assert(mapped.usb.keys(kBackspace)==1 && mapped.c.stage()==Idle);
  mapped.a=true; mapped.step(100); mapped.a=false; mapped.step(40);
  assert(mapped.c.stage()==Starting && mapped.tx(mapped.packet(RecordAck,mapped.job()))==Okay);
  assert(storeMap()==BadState);
  mapped.a=true; mapped.step(100); mapped.a=false; mapped.step(40);
  assert(mapped.c.stage()==Finalizing);
  assert(mapped.text("right key",mapped.job())==Okay); mapped.step(1200);
  assert(mapped.c.stage()==Idle && mapped.usb.keys(kEnter)==0);
  Rig restarted(Toggle); restarted.c.restoreBindings(persistedMap);
  restarted.position=RightReserved; restarted.step(180);
  assert(restarted.c.action(0)==SingleErase && restarted.c.action(1)==Voice);
  assert(restarted.c.lampColor(1,Off,mapColors)==rgb5(1,8,28));

  Rig shortcuts(Hold);
  const auto shortcutSlot = Bindings::offset(Center,1);
  const auto shortcutOffset = Bindings::shortcutOffset(shortcutSlot);
  auto custom = map.packed;
  custom[shortcutSlot] = Shortcut;
  custom[shortcutOffset] = bridge::kCtrl | bridge::kShift;
  custom[shortcutOffset+1] = 0x0e; // K
  std::array<uint8_t,2+Bindings::kShortcutBytes> chordFrame{StageShortcuts,255};
  std::copy_n(custom.data()+Bindings::kLayoutBytes,Bindings::kShortcutBytes,chordFrame.data()+2);
  std::array<uint8_t,kPacket> layoutFrame{SetShortcutBindings,1};
  std::copy_n(custom.data(),Bindings::kLayoutBytes,layoutFrame.data()+2);
  Bindings storedShortcuts;
  auto stageShortcuts = [&] {
    const auto result = shortcuts.c.stageShortcuts(chordFrame.data(),chordFrame.size(),false);
    shortcuts.c.ack(chordFrame[1],result);
    return result;
  };
  auto storeShortcuts = [&](bool writeOK = true) {
    return shortcuts.c.configureBindings(layoutFrame.data(),layoutFrame.size(),false,[&](const auto& bytes) {
      return writeOK && storedShortcuts.read(bytes.data(),bytes.size());
    });
  };
  assert(storeShortcuts()==BadFrame);
  assert(stageShortcuts()==Okay);
  shortcuts.c.newHostSession();
  assert(storeShortcuts()==BadFrame); // No layout can use a staging frame from a previous session.
  assert(stageShortcuts()==Okay && storeShortcuts(false)==StorageError && shortcuts.c.action(1)==RepeatErase);
  const auto usageIndex = 2+shortcutOffset+1-Bindings::kLayoutBytes;
  chordFrame[usageIndex]=0x39;
  assert(stageShortcuts()==Okay && storeShortcuts()==BadFrame);
  chordFrame[usageIndex]=0x0e;
  assert(stageShortcuts()==Okay && storeShortcuts()==Okay && storedShortcuts.packed==custom);
  assert(shortcuts.c.action(1)==Shortcut && shortcuts.usb.keys(0x0e)==0);
  shortcuts.c.ack(2,Okay); shortcuts.c.bindingsPage(2);
  assert(shortcuts.c.statusWithPalette(shortcuts.usb.time,true,mapColors)[15]==Unassigned);
  std::array<uint8_t,kPacket> legacyEdit{SetBindings,3};
  std::copy_n(custom.data(),Bindings::kLayoutBytes,legacyEdit.data()+2);
  legacyEdit[2+shortcutSlot]=Unassigned;
  legacyEdit[2]=PairBLE;
  assert(shortcuts.c.configureBindings(legacyEdit.data(),legacyEdit.size(),false,[&](const auto& bytes) {
    return storedShortcuts.read(bytes.data(),bytes.size());
  })==Okay);
  assert(storedShortcuts.packed[0]==PairBLE && storedShortcuts.packed[shortcutSlot]==Shortcut);
  Rig restored(Hold); restored.c.restoreBindings(storedShortcuts);
  assert(restored.text("abc",0x80000001u)==Okay);
  restored.a=true; restored.step(800);
  assert(restored.c.draft() && restored.usb.keys(0x0e)==0); // No shortcut during a text transfer.
  restored.a=false; restored.step(50); restored.configure(true);
  restored.usb.reports.clear();
  restored.a=true; restored.step(800); restored.a=false; restored.step(50);
  assert(restored.usb.reports.size()==2 && !restored.c.draft());
  assert(std::get<1>(restored.usb.reports[0])==(bridge::kCtrl|bridge::kShift) && std::get<2>(restored.usb.reports[0])==0x0e);
  assert(std::get<1>(restored.usb.reports[1])==0 && std::get<2>(restored.usb.reports[1])==0);
  restored.press(100); restored.step(200);
  assert(restored.usb.keys(kEnter)==0);

  Rig f(Toggle); f.configure(true); f.start(); f.stop(true); assert(f.text("fail",f.job())==Okay);
  f.usb.fail=true; f.step(1200); assert(f.c.result()==USBError && f.usb.keys(kEnter)==0 && !f.c.draft());
  f.configure(true); f.start(); f.stop(true); assert(f.text("usb unplug",f.job())==Okay);
  f.step(30); f.online=false; f.step(250); f.online=true; f.step(1200);
  assert(f.c.result()==USBError && f.usb.keys(kEnter)==0 && std::get<2>(f.usb.reports.back())==0);

  Rig q(Hold); q.b=true; q.step(480); assert(q.c.stage()==Starting); q.b=false; q.step(45);
  assert(q.c.stage()==Finalizing);
  auto skip=q.packet(Skip,q.job(),7); skip[6]=1; assert(q.tx(skip)==Okay); q.step(450);
  assert(q.usb.keys(kEnter)==0 && q.c.stage()==Idle);

  Rig config(Hold); config.configure(true);
  config.position=LeftConfig; config.step(160);
  assert(config.c.mode()==Configuration && !config.c.pairOpen(config.usb.time));
  const auto originalReports=config.usb.reports.size();
  config.a=true; config.step(800); config.a=false; config.step(90);
  assert(config.usb.reports.size()==originalReports && config.c.preferredMode()==Hold);
  assert(config.text("blocked",0x80000001)==Unavailable);
  config.press(100); assert(config.c.preferredMode()==Toggle && config.c.status(config.usb.time,true)[4]==2);
  config.online=false; config.step(160); config.press(1999);
  assert(!config.c.pairOpen(config.usb.time) && config.c.preferredMode()==Toggle);
  config.press(2000);
  assert(config.c.pairOpen(config.usb.time) && config.c.preferredMode()==Toggle);
  config.step(60000); assert(!config.c.pairOpen(config.usb.time));
  config.press(2000); assert(config.c.pairOpen(config.usb.time));
  config.position=RightReserved; config.step(160);
  assert(config.c.mode()==Reserved && !config.c.pairOpen(config.usb.time));
  config.online=true; config.step(160); config.press(760); config.a=true; config.step(80);
  config.a=false; config.step(50);
  assert(config.c.preferredMode()==Toggle && config.c.stage()==Idle);
  assert(config.usb.keys(kBackspace)==0 && config.usb.keys(kEnter)==0);
  config.position=Center; config.step(150); assert(config.c.mode()==Toggle);
  Rig recovered(config.c.preferredMode()); assert(recovered.c.mode()==Toggle);
  recovered.a=true; recovered.step(120); assert(recovered.usb.keys(kBackspace)==1);
  recovered.position=LeftConfig; recovered.step(150); assert(recovered.c.mode()==Toggle);
  recovered.a=false; recovered.step(90);
  assert(recovered.c.mode()==Configuration && std::get<2>(recovered.usb.reports.back())==0);

  Rig settings(Hold);
  settings.usb.reports.clear();  // Ignore the startup all-keys-up report.
  int savedKeys=0;
  auto setKey=[&](uint8_t field, uint8_t value, bool storageOK=true) {
    uint8_t frame[]{SetKey,1,field,value};
    return settings.c.configureKey(frame,sizeof(frame),settings.a || settings.b,[&](KeyField k,uint8_t v) {
      assert(k==field && v==value); ++savedKeys; return storageOK;
    });
  };
  assert(setKey(VoiceModeField,3)==BadFrame && savedKeys==0);
  settings.c.setAuth(false);
  assert(setKey(VoiceModeField,Toggle)==Denied && savedKeys==0);
  settings.c.setAuth(true);
  assert(setKey(VoiceModeField,Toggle,false)==StorageError && settings.c.preferredMode()==Hold);
  assert(setKey(VoiceModeField,Toggle)==Okay && settings.c.mode()==Toggle && settings.usb.reports.empty());
  assert(setKey(VoiceModeField,Toggle)==Okay && savedKeys==2);
  settings.position=LeftConfig; settings.step(160); settings.press(100);
  assert(settings.c.status(settings.usb.time,true)[4]==Hold);
  settings.position=Center; settings.step(160);
  settings.a=true;
  assert(setKey(Key1Field,SingleBackspace)==BadState);
  settings.a=false;
  assert(setKey(Key1Field,SingleBackspace)==Okay);
  settings.a=true; settings.step(900);
  assert(settings.usb.keys(kBackspace)==1 && std::get<2>(settings.usb.reports.back())==0);
  const auto release=settings.usb.reports.back();
  assert(std::get<0>(release)-std::get<0>(settings.usb.reports[settings.usb.reports.size()-2])==kBackspacePulseMS);
  settings.a=false; settings.step(90);
  assert(setKey(Key1Field,NoBackspace)==Okay && settings.c.status(settings.usb.time,true)[3]>>6==NoBackspace);
  settings.a=true; settings.step(900); settings.a=false; settings.step(90);
  assert(settings.usb.keys(kBackspace)==1);
  settings.start();
  assert(setKey(VoiceModeField,Toggle)==BadState);
  settings.stop();
  assert(settings.text("abort still works",settings.job())==Okay);
  settings.step(40); settings.a=true; settings.step(80); settings.a=false; settings.step(50);
  assert(settings.c.result()==Cancelled && settings.usb.keys(kEnter)==0);

  Rig color(Hold);
  color.usb.reports.clear();
  Palette lights, proposed;
  proposed.colors[HoldLight-1]=rgb5(10,21,30);
  proposed.colors[PairLight-1]=0;
  auto change=proposed.snapshot({SetLights,1});
  int writes=0;
  std::array<uint8_t,Palette::kBytes> persisted{};
  bool storageOK=false;
  auto setPalette=[&] {
    return color.c.configureLights(change.data(),change.size(),color.a || color.b,lights,[&](auto bytes) {
      ++writes; if (storageOK) persisted=bytes; return storageOK;
    });
  };
  const auto standard=lights.colors;
  color.c.setAuth(false);
  assert(setPalette()==Denied && writes==0);
  color.c.setAuth(true);
  change.back()|=0x80;
  assert(setPalette()==BadFrame && writes==0);
  change.back()&=0x7f;
  assert(setPalette()==StorageError && lights.colors==standard);
  storageOK=true;
  color.start();
  assert(setPalette()==BadState && color.c.lights(color.usb.time)[1]==RecordLight);
  color.stop();
  assert(color.c.lights(color.usb.time)[1]==(ProcessLight | kBlink));
  auto preview=color.packet(Skip,color.job(),7);
  assert(color.tx(preview)==Okay);
  assert(setPalette()==Okay && lights.colors==proposed.colors && writes==2);
  assert(setPalette()==Okay && writes==2 && color.usb.reports.empty());
  Palette reboot;
  assert(reboot.read(persisted.data(),persisted.size()) && reboot.colors==lights.colors);
  color.position=LeftConfig; color.step(160); color.press(2000);
  const auto pair=color.c.lights(color.usb.time);
  assert(pair[0]==HoldLight && pair[1]==(PairLight | kBlink) && reboot.color(pair[1])==0);
  color.position=RightReserved; color.step(160);
  const std::array<uint8_t,2> off{Off,Off};
  assert(color.c.lights(color.usb.time)==off);
  color.position=Center; color.online=false; color.step(160);
  assert(color.c.lights(color.usb.time)[0]==UsbLight);
  change=Palette{}.snapshot({SetLights,1});
  assert(setPalette()==Okay && lights.colors==standard);
  uint8_t readPage[]{ReadLights,11,0};
  color.c.setAuth(false);
  assert(color.c.requestPalettePage(readPage,sizeof(readPage))==Denied);
  color.c.setAuth(true);
  readPage[2]=kPalettePages;
  assert(color.c.requestPalettePage(readPage,sizeof(readPage))==BadFrame);
  readPage[2]=0;
  color.online=true; color.step(160); color.start();
  assert(color.c.requestPalettePage(readPage,sizeof(readPage))==BadState);
  assert(color.c.statusWithPalette(color.usb.time,true,lights)[14]==0);
  std::cout<<"DualKey: gestures, key settings, LED state and storage, pairing, UTF-8, CRC, retry, USB/BLE abort, and Enter authorization tests passed\n";
}
