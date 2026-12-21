/// Hosts that live on the machine itself, the LAN or a private VPN overlay
/// (Tailscale / EasyTier 100.64.0.0/10, RFC1918, ULA, `.local`, `.ts.net`).
///
/// Plain HTTP to these hosts never leaves the private network, so Ares treats
/// them as trusted origins the same way it treats HTTPS and loopback.
bool isPrivateHost(String host) {
  var name = host.toLowerCase().trim();
  if (name.startsWith('[')) name = name.substring(1);
  if (name.endsWith(']')) name = name.substring(0, name.length - 1);
  while (name.endsWith('.')) {
    name = name.substring(0, name.length - 1);
  }
  const suffixes = [
    '.ts.net',
    '.local',
    '.lan',
    '.home.arpa',
    '.internal',
    '.localhost',
  ];
  if (name == 'localhost' ||
      suffixes.any(name.endsWith) ||
      (!name.contains('.') && !name.contains(':'))) {
    return true;
  }
  if (name.contains(':')) {
    return name == '::1' ||
        name.startsWith('fc') ||
        name.startsWith('fd') ||
        name.startsWith('fe80');
  }
  final octets = name.split('.').map(int.tryParse).toList();
  if (octets.length != 4 || octets.any((o) => o == null)) return false;
  final a = octets[0]!, b = octets[1]!;
  return a == 10 ||
      a == 127 ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 192 && b == 168) ||
      (a == 100 && b >= 64 && b <= 127) ||
      (a == 169 && b == 254);
}

/// Whether [uri] is a trusted transport: HTTPS, or plain HTTP toward a
/// loopback / LAN / VPN host.
bool isTrustedPrivateOrigin(Uri uri) =>
    uri.scheme == 'https' || (uri.scheme == 'http' && isPrivateHost(uri.host));

/// Whether [scheme] over [host] is a trusted transport.
bool isTrustedPrivateSchemeHost(String scheme, String host) =>
    scheme == 'https' || (scheme == 'http' && isPrivateHost(host));
