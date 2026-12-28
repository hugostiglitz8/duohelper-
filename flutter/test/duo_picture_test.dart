import 'package:flutter_hbb/duo/duo_picture.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const normal = DuoPictureMode.normal, hd = DuoPictureMode.hd;
  const hifi = DuoPictureMode.hifi, custom = DuoPictureMode.custom;

  DuoPictureMode start(String saved, String quality,
          {String told = '',
          int bits = 50,
          int fps = 0,
          bool chip = true,
          bool mobileData = false}) =>
      duoStartMode(
          saved: saved,
          told: told,
          quality: quality,
          bits: bits,
          fps: fps,
          chip: chip,
          mobileData: mobileData);

  test('a computer without a choice', () {
    expect(start('', 'balanced'), hd);
    expect(start('', 'balanced', mobileData: true), normal);
    expect(start('', 'balanced', chip: false), normal);
    expect(start('', 'low'), normal);
    // Turned up by hand to make the best of the old way.
    expect(start('', 'custom', bits: 80, fps: 60), hd);
    expect(start('', 'custom', bits: 900, fps: 60), custom);
  });

  test('what older versions left', () {
    expect(start('300/60', 'custom', bits: 300, fps: 60), hd);
    expect(start('300/60', 'low'), normal);
    expect(start('300/60', 'balanced'), normal);
    expect(start('plain', 'balanced'), hd);
    // HiFi was the name of today's HD.
    expect(
        start('hifi', 'custom', told: 'custom/300/60', bits: 300, fps: 60), hd);
    expect(start('normal', 'custom', told: 'custom/75/30', bits: 75, fps: 30),
        normal);
    expect(start('low', 'low', told: 'low'), normal);
  });

  test('a choice stays, but HD waits while on mobile data', () {
    for (final m in [normal, hd, custom]) {
      expect(start(m.name, 'balanced'), m);
    }
    expect(start('hd', 'custom', mobileData: true), normal);
    expect(start('hd', 'best', chip: false), hd);
  });

  test("a pick in RustDesk's own menu stays", () {
    const told = 'custom/300/60';
    expect(start('', 'custom', told: told, bits: 300, fps: 60), hd);
    expect(start('', 'best', told: told), custom);
    expect(start('hd', 'balanced', told: told), custom);
    expect(start('hd', 'custom', told: told, bits: 80, fps: 60), custom);
    // Away from home it was Normal; back home it is HD again.
    expect(start('hd', 'balanced', told: 'balanced'), hd);
    expect(start('', 'balanced', told: 'balanced', chip: false), normal);
  });

  test('what RustDesk is told', () {
    expect(duoStreamFor(hd, chip: true)!.custom, (bits: 300, fps: 60));
    expect(duoStreamFor(hd, chip: false)!.quality, 'best');
    for (final chip in [true, false]) {
      expect(duoStreamFor(normal, chip: chip)!.quality, 'balanced');
      expect(duoStreamFor(hifi, chip: chip), null);
      expect(duoStreamFor(custom, chip: chip), null);
    }
  });

  test('only mobile data', () {
    const cell = (name: 'pdp_ip0', addresses: ['10.20.30.40']);
    const wifi = (name: 'en0', addresses: ['192.168.0.22']);
    const nothing = (name: 'en2', addresses: ['169.254.7.7']);
    const vpn = (name: 'utun4', addresses: ['100.64.0.3']);
    expect(duoOnlyMobileData([cell, vpn]), true);
    expect(duoOnlyMobileData([cell, nothing]), true);
    // Many mobile networks have only IPv6.
    const cell6 = (name: 'pdp_ip0', addresses: ['2600:380::7']);
    const own = (name: 'en2', addresses: ['192.0.0.2', 'fe80::1']);
    expect(duoOnlyMobileData([cell6]), true);
    expect(duoOnlyMobileData([cell6, own]), true);
    expect(duoOnlyMobileData([cell6, wifi]), false);
    expect(duoOnlyMobileData([cell, wifi, vpn]), false);
    expect(duoOnlyMobileData([wifi]), false);
    // Better too sharp than wrong about a network we can't name.
    expect(duoOnlyMobileData([vpn]), false);
  });
}
