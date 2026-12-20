// ignore_for_file: non_constant_identifier_names

import 'package:hermes_android/l10n/app_localizations.dart';

/// Localized embedded-EasyTier UI strings, following the same extension
/// pattern as the embedded-Tailscale strings so checked-in generated
/// localizations need no manual edit.
extension EasytierAppLocalizations on AppLocalizations {
  String get easytier_title => 'Embedded EasyTier';
  String get easytier_subtitle =>
      'Route only this saved Hermes host and port through an in-process EasyTier node. No Android VPN is used.';
  String get easytier_enable => 'Use embedded EasyTier for this connection';
  String get easytier_unavailable =>
      'Native EasyTier support is not present in this build. The connection remains unchanged.';
  String get easytier_mode => 'Join mode';
  String get easytier_mode_config_server => 'EasyTier Pro config server';
  String get easytier_mode_manual => 'Network name + secret';
  String get easytier_config_server => 'Config server URL';
  String get easytier_config_server_hint =>
      'tcp://et-web.console.easytier.net:22020/etk_...';
  String get easytier_machine_id => 'Machine ID (UUID)';
  String get easytier_machine_id_hint =>
      'Register this ID as a device in the EasyTier Pro console';
  String get easytier_secure_mode => 'Secure mode';
  String get easytier_network_name => 'Network name';
  String get easytier_network_secret => 'Network secret';
  String get easytier_network_secret_masked => 'Secret stored securely: ';
  String get easytier_hostname => 'Node hostname';
  String get easytier_ipv4 => 'Virtual IPv4';
  String get easytier_ipv4_hint => '10.144.0.20/16';
  String get easytier_peers => 'Peer URIs (optional, one per line)';
  String get easytier_peers_hint => 'tcp://114.66.54.139:11010';
  String get easytier_status => 'Node status';
  String get easytier_retry => 'Retry start';
  String get easytier_cancel => 'Cancel';
  String get easytier_validation =>
      'Check the EasyTier settings: config server URL and machine UUID, or network name, virtual IPv4 and peer URIs.';
  String get easytier_operation_failed =>
      'The EasyTier settings could not be changed. No direct-network fallback was enabled.';
  String get easytier_guidance =>
      'The node runs inside Ares and only this saved host and port use it. Other apps keep their normal network.';
  String get easytier_config_server_failed =>
      'The config server did not hand this node a network. Register the machine ID in the EasyTier Pro console, or use network name + secret.';
  String get easytier_generate_machine_id => 'Generate new ID';
}
