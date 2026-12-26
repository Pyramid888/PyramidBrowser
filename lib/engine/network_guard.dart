import 'dart:io';

bool isPrivateNetworkHost(String input) {
  var host = input.trim().toLowerCase();
  if (host.startsWith('[') && host.endsWith(']')) {
    host = host.substring(1, host.length - 1);
  }
  while (host.endsWith('.')) {
    host = host.substring(0, host.length - 1);
  }
  if (host.isEmpty) return false;

  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.lan') ||
      host.endsWith('.internal') ||
      host.endsWith('.localdomain') ||
      host.endsWith('.home') ||
      host.endsWith('.private') ||
      host == 'home.arpa' ||
      host.endsWith('.home.arpa')) {
    return true;
  }

  final address = InternetAddress.tryParse(host);
  if (address != null) {
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      return _isNonPublicIpv4(bytes);
    }
    if (address.type == InternetAddressType.IPv6 && bytes.length == 16) {
      final mappedV4 = bytes.take(10).every((byte) => byte == 0) &&
          bytes[10] == 0xff &&
          bytes[11] == 0xff;
      final compatibleV4 = bytes.take(12).every((byte) => byte == 0);
      final nat64WellKnown = bytes[0] == 0x00 &&
          bytes[1] == 0x64 &&
          bytes[2] == 0xff &&
          bytes[3] == 0x9b &&
          bytes.skip(4).take(8).every((byte) => byte == 0);
      if (mappedV4 || compatibleV4 || nat64WellKnown) {
        return _isNonPublicIpv4(bytes.sublist(12));
      }

      final unspecified = bytes.every((byte) => byte == 0);
      final loopback = bytes.take(15).every((byte) => byte == 0) && bytes[15] == 1;
      final uniqueLocal = (bytes[0] & 0xfe) == 0xfc;
      final linkLocal = bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80;
      final siteLocal = bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0xc0;
      final multicast = bytes[0] == 0xff;
      final documentation = bytes[0] == 0x20 &&
          bytes[1] == 0x01 &&
          bytes[2] == 0x0d &&
          bytes[3] == 0xb8;
      return unspecified ||
          loopback ||
          uniqueLocal ||
          linkLocal ||
          siteLocal ||
          multicast ||
          documentation;
    }
  }

  // Single-label hostnames are local names on common home and office networks.
  return !host.contains('.');
}

bool _isNonPublicIpv4(List<int> bytes) {
  if (bytes.length != 4) return false;
  final a = bytes[0];
  final b = bytes[1];
  final c = bytes[2];
  return a == 0 ||
      a == 10 ||
      a == 127 ||
      (a == 100 && b >= 64 && b <= 127) ||
      (a == 169 && b == 254) ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 192 && b == 0) ||
      (a == 192 && b == 2) ||
      (a == 192 && b == 88 && c == 99) ||
      (a == 192 && b == 168) ||
      (a == 198 && (b == 18 || b == 19)) ||
      (a == 198 && b == 51 && c == 100) ||
      (a == 203 && b == 0 && c == 113) ||
      a >= 224;
}
