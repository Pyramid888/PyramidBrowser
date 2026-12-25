import 'package:flutter_test/flutter_test.dart';
import 'package:pyramid_browser/engine/network_guard.dart';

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
    ]) {
      expect(isPrivateNetworkHost(host), isTrue, reason: host);
    }
  });

  test('keeps public hostnames and public IP addresses available', () {
    for (final host in [
      'example.com',
      'www.mozilla.org',
      '8.8.8.8',
      '1.1.1.1',
      '2606:4700:4700::1111',
    ]) {
      expect(isPrivateNetworkHost(host), isFalse, reason: host);
    }
  });

  test('normalizes brackets, uppercase and a trailing DNS dot', () {
    expect(isPrivateNetworkHost('[::1]'), isTrue);
    expect(isPrivateNetworkHost('LOCALHOST.'), isTrue);
    expect(isPrivateNetworkHost('Router.LOCAL.'), isTrue);
  });
}
