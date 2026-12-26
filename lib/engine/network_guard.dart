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

  if (host.contains('%')) {
    if (host.contains(':')) {
      host = host.substring(0, host.indexOf('%'));
    } else {
      return true;
    }
  }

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

  // Numeric URL host forms such as 127.1, 0177.0.0.1 and single
  // integer IPv4 values are normalized inconsistently by URL stacks. Only
  // canonical dotted-decimal IPv4 is accepted here; other numeric forms fail closed.
  if (RegExp(r'^[0-9.]+$').hasMatch(host)) {
    final parts = host.split('.');
    if (parts.length != 4 ||
        parts.any((part) =>
            part.isEmpty ||
            (part.length > 1 && part.startsWith('0')) ||
            !RegExp(r'^\d{1,3}$').hasMatch(part))) {
      return true;
    }
    final octets = parts.map(int.parse).toList(growable: false);
    if (octets.any((octet) => octet > 255)) return true;
    return _isNonPublicIpv4(octets);
  }

  if (RegExp(r'^0x[0-9a-f.]+$').hasMatch(host)) return true;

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

  // An unparseable colon-bearing host is an invalid IPv6 literal, not a public DNS name.
  if (host.contains(':')) return true;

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


typedef HostAddressResolver = Future<List<InternetAddress>> Function(String host);

/// Best-effort DNS preflight for navigations started by the browser UI.
///
/// Every returned address must be public. Resolver errors are allowed through
/// because the embedded engine may use its own DNS-over-HTTPS configuration;
/// this check is not DNS pinning and cannot protect redirects or subresources.
Future<bool> hasNoKnownPrivateDnsAnswers(
  String host, {
  HostAddressResolver? lookup,
}) async {
  final normalized = host.trim();
  if (normalized.isEmpty || isPrivateNetworkHost(normalized)) return false;
  if (InternetAddress.tryParse(normalized) != null) return true;

  try {
    final resolver = lookup ?? (name) => InternetAddress.lookup(name);
    final addresses = await resolver(normalized).timeout(const Duration(seconds: 3));
    if (addresses.isEmpty) return true;
    return addresses.every((address) => !isPrivateNetworkHost(address.address));
  } catch (_) {
    // A DNS error is not proof of a private destination; the engine will
    // perform its own request and report its normal navigation error.
    return true;
  }
}
