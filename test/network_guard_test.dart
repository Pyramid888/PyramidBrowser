import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:strasse_browser/engine/network_guard.dart';

void main() {
  test('blocks loopback, private IPv4 and link-local IPv4 destinations', () {
    for (final host in [
      '127.0.0.1',
      '10.0.0.8',
      '172.16.0.1',
      '172.31.255.255',
      '192.168.1.1',
      '169.254.10.2',
      '0.1.2.3',
    ]) {
      expect(isPrivateNetworkHost(host), isTrue, reason: host);
    }
  });

  test('blocks local hostnames and private IPv6 destinations', () {
    for (final host in [
      'localhost',
      'router.local',
      'nas.lan',
      'service.internal',
      'printer',
      '::1',
      'fc00::1',
      'fd12:3456::1',
      'fe80::1',
      '::ffff:192.168.1.2',
      '::ffff:192.168.1.2%25eth0',
    ]) {
      expect(isPrivateNetworkHost(host), isTrue, reason: host);
    }
  });

  test('blocks shared, documentation, benchmark and multicast IPv4 ranges', () {
    for (final host in [
      '100.64.0.1',
      '100.127.255.254',
      '192.0.0.8',
      '192.0.2.10',
      '192.88.99.1',
      '198.18.0.1',
      '198.19.255.254',
      '198.51.100.8',
      '203.0.113.8',
      '224.0.0.1',
      '240.0.0.1',
    ]) {
      expect(isPrivateNetworkHost(host), isTrue, reason: host);
    }
    expect(isPrivateNetworkHost('100.128.0.1'), isFalse);
    expect(isPrivateNetworkHost('198.20.0.1'), isFalse);
  });

  test('blocks IPv6 mapped, compatible, NAT64, multicast and documentation ranges', () {
    for (final host in [
      '::ffff:7f00:1',
      '::ffff:192.168.1.2',
      '::a00:1',
      '64:ff9b::a00:1',
      'ff02::1',
      '2001:db8::1',
      'fec0::1',
    ]) {
      expect(isPrivateNetworkHost(host), isTrue, reason: host);
    }
  });

  test('blocks ambiguous and non-canonical numeric IPv4 host forms', () {
    for (final host in [
      '0177.0.0.1',
      '01.2.3.4',
      '127.1',
      '2130706433',
      '0x7f000001',
      '0x7f.0.0.1',
      '256.0.0.1',
      '1.2.3',
    ]) {
      expect(isPrivateNetworkHost(host), isTrue, reason: host);
    }
    expect(isPrivateNetworkHost('8.8.8.8'), isFalse);
  });

  test('keeps public hostnames and public IP addresses available', () {
    for (final host in [
      'example.com',
      'www.mozilla.org',
      '8.8.8.8',
      '1.1.1.1',
      '2606:4700:4700::1111',
      '100.128.0.1',
      '198.20.0.1',
    ]) {
      expect(isPrivateNetworkHost(host), isFalse, reason: host);
    }
  });

  test('normalizes brackets, uppercase and a trailing DNS dot', () {
    expect(isPrivateNetworkHost('[::1]'), isTrue);
    expect(isPrivateNetworkHost('LOCALHOST.'), isTrue);
    expect(isPrivateNetworkHost('Router.LOCAL.'), isTrue);
  });
  test('DNS preflight rejects a hostname with any private address answer', () async {
    final accepted = await hasNoKnownPrivateDnsAnswers(
      'rebinding.example',
      lookup: (_) async => [
        InternetAddress.tryParse('93.184.216.34')!,
        InternetAddress.tryParse('192.168.1.40')!,
      ],
    );
    expect(accepted, isFalse);
  });

  test('DNS preflight permits public addresses and public-only answers', () async {
    expect(
      await hasNoKnownPrivateDnsAnswers('93.184.216.34'),
      isTrue,
    );
    expect(
      await hasNoKnownPrivateDnsAnswers(
        'public.example',
        lookup: (_) async => [
          InternetAddress.tryParse('93.184.216.34')!,
          InternetAddress.tryParse('2606:4700:4700::1111')!,
        ],
      ),
      isTrue,
    );
  });

  test('DNS preflight does not replace the engine resolver when system DNS fails', () async {
    expect(
      await hasNoKnownPrivateDnsAnswers(
        'doh-only.example',
        lookup: (_) async => throw const SocketException('No system DNS result'),
      ),
      isTrue,
    );
  });

}
