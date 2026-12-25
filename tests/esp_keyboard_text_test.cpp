#include "text_bridge.h"
#include <cassert>
#include <iostream>
#include <vector>

using Bridge = bridge::TextBridge;
using Packet = Bridge::Packet;
struct Output {
  uint32_t clock = 0;
  std::vector<hid_report_t> reports;
  uint32_t now() const { return clock; }
  bool sendReport(hid_report_t report) { reports.push_back(report); return true; }
};

int main() {
  bridge::Shortcuts keys;
  assert(!keys.update(false,false,true,false,1) && !keys.alt);
  assert(!keys.update(true,false,true,false,1) && !keys.alt);
  keys.update(true,false,false,false,0);
  assert(keys.update(true,true,false,true,2) && keys.u);
  assert(!keys.update(true,true,false,true,2) && keys.u);
  assert(!keys.update(true,false,false,true,1) && keys.u);
  keys.update(true,false,false,false,0);
  assert(!keys.update(true,false,false,true,1) && !keys.u);
  assert(!keys.update(true,true,false,true,2) && !keys.u);
  keys.update(true,false,false,false,0);
  assert(!keys.update(true,false,true,false,1) && keys.alt);
  keys.update(true,false,true,false,2);
  assert(!keys.alt); // A physical chord returns Alt to USB until release.
  keys.update(true,false,true,false,1);
  assert(!keys.alt);
  bridge::PairGesture gesture;
  assert(!gesture.update(true,true,true,3,0,1));
  assert(!gesture.update(true,true,false,2,100,1));
  assert(!gesture.update(false,false,false,0,3000,1));
  assert(!gesture.update(true,true,true,3,4000,1));
  assert(!gesture.update(false,false,false,0,6100,2));
  assert(!gesture.update(true,true,true,3,7000,2));
  assert(!gesture.update(true,true,true,4,9100,2));
  assert(!gesture.update(false,false,false,0,9200,2));
  assert(!gesture.update(true,true,true,3,10000,2));
  assert(!gesture.update(true,false,true,2,12000,2));
  assert(gesture.update(false,false,false,0,12100,2));
  assert(!gesture.update(false,false,false,0,12200,2));
  std::vector<std::pair<Packet,size_t>> frames;
  for (std::string line; std::getline(std::cin,line);) {
    Packet p{};
    assert(line.size()%2 == 0 && line.size() <= 40);
    for (size_t i=0; i<line.size(); i+=2) p[i/2] = std::stoul(line.substr(i,2),nullptr,16);
    frames.emplace_back(p,line.size()/2);
  }
  assert(frames.size() >= 4);
  for (int scenario=0; scenario<=12; ++scenario) {
    Bridge b;
    Output usb;
    auto tick = [&] { ++usb.clock; b.tick(usb,true,1,false); };
    for (int i=0; i<200; ++i) tick();
    assert(usb.reports.size()==1 && !usb.reports[0].keyboard_report.keycode[0]);
    usb.reports.clear();
    b.link(true,usb.now());
    bool saveOK = false;
    auto send = [&](Packet p,size_t n) {
      b.receive(p,n,usb.now(),false,[&](const Bridge::Token&){ return saveOK; });
      auto s = b.status(usb.now());
      assert(s[1]==5 && s[18]==p[1] && (s[3] & 0xe0)==0x20);
      return s[19];
    };
    Packet auth{voice::Enroll,33,7};
    assert(send(auth,18)==voice::Denied);
    b.scan(0,true,usb.now());
    assert(b.indicator(usb.now())==0x000064);
    assert(b.indicator(usb.now()+300)==0);
    assert(b.indicator(usb.now()+600)==0x000064);
    usb.clock += 60000;
    assert(b.indicator(usb.now())==0x640000);
    usb.clock += 2000;
    assert(b.indicator(usb.now())==Bridge::Original);
    assert(b.expired(usb.now()));
    b.link(false,usb.now()); b.link(true,usb.now());
    assert(send(auth,18)==voice::Denied);
    b.scan(0,true,usb.now());
    assert(send(auth,18)==voice::StorageError && !b.bound);
    assert(b.indicator(usb.now())==0x640000);
    saveOK = true;
    assert(send(auth,18)==voice::Okay && b.bound);
    assert(b.indicator(usb.now())==0x006400);
    usb.clock += 2000;
    assert(b.indicator(usb.now())==Bridge::Original);
    b.link(false,usb.now()); b.link(true,usb.now());
    assert(send(frames[0].first,14)==voice::Denied);
    auth[0] = voice::Authenticate; auth[2]++;
    assert(send(auth,18)==voice::Denied);
    auth[2]--;
    assert(send(auth,18)==voice::Okay);
    auto invalidJob = frames[0].first;
    invalidJob[5] = 0;
    assert(send(invalidJob,14)==voice::BadFrame);
    assert(send({voice::Configure,34,1},3)==voice::BadFrame);
    assert(send({voice::ReadBindings,35,0},3)==voice::BadFrame);
    assert(send({voice::Heartbeat,36},2)==voice::Okay);
    b.scan(1,false,usb.now());
    assert(send(frames[0].first,14)==voice::Unavailable);
    b.scan(0,false,usb.now());
    if (scenario == 8 || scenario>=11) {
      assert(!b.enabled());
      assert(send({20,37},2)==voice::Okay && b.enabled());
      for (int i=0;i<50;++i) tick();
      b.scan(2,false,usb.now(),false,true);
      b.scan(0,false,usb.now());
      assert(b.status(usb.now())[4]==129);
      for (int i=0;i<50;++i) tick();
      b.scan(1,false,usb.now(),true);
      for (int i=0;i<400;++i) tick();
      assert(b.status(usb.now())[2]==voice::Starting);
      assert(send({voice::RecordAck,38,1},6)==voice::Okay);
      assert(b.status(usb.now())[2]==voice::Recording);
      assert(b.indicator(usb.now())==0x640000);
      if (scenario>=11) {
        assert(send({voice::ProbeParts,39},2)==voice::Okay);
        for (auto [p,n]:frames) {
          if (p[0]==voice::Begin) { p[0]=voice::BeginPart; p[14]=1; n=18; }
          assert(send(p,n)==voice::Okay);
        }
        tick();
        if (scenario==12) b.scan(1,false,usb.now());
        for (int i=0;i<4000;++i) tick();
        const auto state=b.status(usb.now());
        if (scenario==12) {
          assert(state[2]==voice::Idle && usb.reports.size()==2);
          assert(usb.reports.back().keyboard_report.keycode[0]==0);
        } else {
          assert(state[2]==voice::Recording && voice::readLE(state.data()+10,4)==0x80000001);
          b.scan(0,false,usb.now());
          for (int i=0;i<50;++i) tick();
          assert(send({voice::Skip,40,1},7)==voice::Okay);
          assert(b.status(usb.now())[2]==voice::Idle);
        }
        continue;
      }
      b.scan(0,false,usb.now());
      for (int i=0;i<50;++i) tick();
      assert(b.status(usb.now())[2]==voice::Finalizing);
      const auto yellow=b.indicator(usb.now());
      assert((yellow>>16)==((yellow>>8)&255) && !(yellow&255) && yellow);
      assert(b.indicator(usb.now()+80)!=yellow);
    }
    for (auto [p,n]:frames) {
      if (scenario==8) p[5]=0;
      if (scenario>=9 && p[0]==voice::Begin) p[12]=3;
      if (scenario==1 && p[0]==voice::Begin) p[8]^=1;
      if (scenario==2 && p[0]==voice::Chunk) p[6]++;
      const auto result=send(p,n);
      if ((scenario==1 && p[0]==voice::End) || (scenario==2 && p[0]==voice::Chunk)) {
        assert(result==voice::BadFrame); break;
      }
      assert(result==voice::Okay);
    }
    assert(usb.reports.empty());
    tick();
    if (scenario==8) assert(b.indicator(usb.now())==0x006400);
    if (scenario>=9) {
      for(int i=0;i<5000 && usb.reports.size()<15;++i) tick();
      if(scenario==10) b.scan(1,false,usb.now());
      for(int i=0;i<5000;++i) tick();
      assert(usb.reports.back().keyboard_report.modifier==0);
      assert(usb.reports.back().keyboard_report.keycode[0]==0);
      // Six ASCII characters then Option, 4 e 2 d, releasing only the digit between presses.
      const uint8_t expected[]={0,0x21,0,0x08,0,0x1f,0,0x07,0};
      assert(usb.reports.size()==(scenario==10 ? 16 : 47));
      for(size_t i=0;i<(scenario==10 ? 3 : 9);++i){
        auto r=usb.reports[12+i].keyboard_report;
        assert(r.modifier==(i==8 ? 0 : 4) && r.keycode[0]==expected[i]);
      }
      continue;
    }
    if (scenario==3) b.scan(1,false,usb.now());
    if (scenario==4) b.link(false,usb.now());
    if (scenario==5) b.tick(usb,false,2,false);
    if (scenario==6) assert(send({voice::Cancel,44},6)==voice::Okay);
    if (scenario==7) b.tick(usb,true,1,true);
    for (int i=0;i<5000;++i) tick();
    assert(b.status(usb.now())[2]==voice::Idle);
    assert(b.indicator(usb.now())==Bridge::Original);
    if (scenario==0 || scenario==8) {
      if (scenario==8) { b.link(false,usb.now()); assert(!b.enabled()); }
      if (!scenario) assert(send(frames[0].first,14)==voice::BadState);
      bool unicode=false;
      for (auto& r:usb.reports) {
        assert(r.report_id==1 && r.keyboard_report.keycode[0]!=0x28);
        unicode |= r.keyboard_report.modifier==3 && r.keyboard_report.keycode[0]==0x18;
      }
      assert(unicode && usb.reports.size()>20);
    } else if (scenario<=2) assert(usb.reports.empty());
    else assert(usb.reports.size()==2);
    if (!usb.reports.empty()) {
      auto last=usb.reports.back().keyboard_report;
      assert(!last.modifier && !last.keycode[0]);
    }
  }
  std::cout << "ESP-KeyBoard: Mac frames, enrollment, CRC, offsets, replay, manual/USB/BLE/Caps/cancel passed\n";
}
