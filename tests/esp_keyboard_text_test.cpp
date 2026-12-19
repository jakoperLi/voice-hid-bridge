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
  for (int scenario=0; scenario<=7; ++scenario) {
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
      assert(s[1]==5 && s[18]==p[1] && !(s[3] & 0xe0));
      return s[19];
    };
    Packet auth{voice::Enroll,33,7};
    assert(send(auth,18)==voice::Denied);
    b.scan(0,true,usb.now());
    usb.clock += 60000;
    assert(b.expired(usb.now()));
    b.link(false,usb.now()); b.link(true,usb.now());
    assert(send(auth,18)==voice::Denied);
    b.scan(0,true,usb.now());
    assert(send(auth,18)==voice::StorageError && !b.bound);
    saveOK = true;
    assert(send(auth,18)==voice::Okay && b.bound);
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
    for (auto [p,n]:frames) {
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
    if (scenario==3) b.scan(1,false,usb.now());
    if (scenario==4) b.link(false,usb.now());
    if (scenario==5) b.tick(usb,false,2,false);
    if (scenario==6) assert(send({voice::Cancel,44},6)==voice::Okay);
    if (scenario==7) b.tick(usb,true,1,true);
    for (int i=0;i<5000;++i) tick();
    assert(b.status(usb.now())[2]==voice::Idle);
    if (scenario==0) {
      assert(send(frames[0].first,14)==voice::BadState);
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
