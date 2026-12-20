// ignore_for_file: non_constant_identifier_names

import 'package:hermes_android/l10n/app_localizations.dart';

/// Localized embedded-EasyTier UI strings, following the same extension
/// pattern as the embedded-Tailscale strings so checked-in generated
/// localizations need no manual edit.
extension EasytierAppLocalizations on AppLocalizations {
  bool get _zh => localeName.toLowerCase().startsWith('zh');

  String get easytier_title => _zh ? '内嵌 EasyTier' : 'Embedded EasyTier';
  String get easytier_subtitle => _zh
      ? '只把这条 Hermes 主机和端口走 Ares 进程内的 EasyTier 节点，不使用系统 VPN。'
      : 'Route only this saved Hermes host and port through an in-process EasyTier node. No Android VPN is used.';
  String get easytier_enable => _zh
      ? '这条连接使用内嵌 EasyTier'
      : 'Use embedded EasyTier for this connection';
  String get easytier_unavailable => _zh
      ? '当前版本未包含 EasyTier 原生支持，连接保持不变。'
      : 'Native EasyTier support is not present in this build. The connection remains unchanged.';
  String get easytier_mode => _zh ? '接入方式' : 'Join mode';
  String get easytier_mode_config_server => _zh
      ? 'EasyTier Pro 配置服务器'
      : 'EasyTier Pro config server';
  String get easytier_mode_manual => _zh
      ? '网络名 + 密钥'
      : 'Network name + secret';
  String get easytier_config_server => _zh ? '配置服务器地址' : 'Config server URL';
  String get easytier_config_server_hint =>
      'tcp://et-web.console.easytier.net:22020/etk_...';
  String get easytier_machine_id => _zh ? '机器 ID（UUID）' : 'Machine ID (UUID)';
  String get easytier_machine_id_hint => _zh
      ? '在 EasyTier Pro 控制台把该 ID 添加为设备'
      : 'Register this ID as a device in the EasyTier Pro console';
  String get easytier_secure_mode => _zh ? '安全模式' : 'Secure mode';
  String get easytier_network_name => _zh ? '网络名' : 'Network name';
  String get easytier_network_secret => _zh ? '网络密钥' : 'Network secret';
  String get easytier_network_secret_masked =>
      _zh ? '密钥已安全保存：' : 'Secret stored securely: ';
  String get easytier_hostname => _zh ? '节点主机名' : 'Node hostname';
  String get easytier_ipv4 => _zh ? '虚拟 IPv4' : 'Virtual IPv4';
  String get easytier_ipv4_hint => '10.144.0.20/16';
  String get easytier_peers => _zh
      ? '对等节点（可选，每行一个）'
      : 'Peer URIs (optional, one per line)';
  String get easytier_peers_hint => 'tcp://114.66.54.139:11010';
  String get easytier_status => _zh ? '节点状态' : 'Node status';
  String get easytier_retry => _zh ? '重试启动' : 'Retry start';
  String get easytier_cancel => _zh ? '取消' : 'Cancel';
  String get easytier_connect =>
      _zh ? '连接 EasyTier 网络' : 'Connect EasyTier network';
  String get easytier_validation => _zh
      ? '请检查 EasyTier 配置：配置服务器地址和机器 UUID，或网络名、虚拟 IPv4 与对等节点。'
      : 'Check the EasyTier settings: config server URL and machine UUID, or network name, virtual IPv4 and peer URIs.';
  String get easytier_operation_failed => _zh
      ? 'EasyTier 设置未能保存或启动，未回退到直连。'
      : 'The EasyTier settings could not be changed. No direct-network fallback was enabled.';
  String get easytier_guidance => _zh
      ? '节点运行在 Ares 进程内，只代理这条已保存的主机和端口，其它应用照常走系统网络。'
      : 'The node runs inside Ares and only this saved host and port use it. Other apps keep their normal network.';
  String get easytier_config_server_failed => _zh
      ? '配置服务器没有给这台设备下发网络。请先在 EasyTier Pro 控制台用临时登录把该机器 ID 加上，或改用「网络名 + 密钥」。'
      : 'The config server did not hand this node a network. Register the machine ID in the EasyTier Pro console, or use network name + secret.';
  String get easytier_generate_machine_id =>
      _zh ? '重新生成 ID' : 'Generate new ID';
  String get easytier_busy => _zh
      ? '内嵌 EasyTier 节点正被占用或正在切换，请稍后再试。'
      : 'The embedded EasyTier node has another owner or a pending transition.';
  String get easytier_advanced => _zh ? '高级设置' : 'Advanced';
  String get easytier_manual_hint => _zh
      ? '也可以不用登录，直接手动填写下面的配置服务器地址。'
      : 'Or fill in the config server below without signing in.';
  String get easytier_pro_login =>
      _zh ? '网页登录 EasyTier Pro（自动填入）' : 'Sign in to EasyTier Pro (auto-fill)';
  String get easytier_pro_login_waiting => _zh
      ? '请在浏览器中打开下面的链接并完成登录，登录后会自动填入并连接：'
      : 'Open this link in a browser and sign in; the settings fill in automatically:';
  String get easytier_pro_login_code => _zh ? '验证码' : 'Code';
  String get easytier_pro_login_polling =>
      _zh ? '等待浏览器中完成登录…' : 'Waiting for browser sign-in…';
  String get easytier_pro_login_success => _zh
      ? '已登录 EasyTier Pro，配置服务器已自动填入。'
      : 'Signed in to EasyTier Pro; the config server was filled in.';
  String get easytier_pro_login_failed => _zh
      ? 'EasyTier Pro 登录失败或超时，请重试。'
      : 'EasyTier Pro sign-in failed or timed out. Try again.';
  String get easytier_pro_login_cancel => _zh ? '取消登录' : 'Cancel sign-in';
  String get easytier_pro_account_failed => _zh
      ? '已登录，但读取工作区或注册密钥失败，请重试。'
      : 'Signed in, but reading the workspace or enrollment key failed. Try again.';
  String get easytier_pro_workspace => _zh ? '工作区' : 'Workspace';
  String easytierStateLabel(String state) {
    if (_zh) {
      return switch (state) {
        'running' => '运行中',
        'starting' => '启动中',
        'stopping' => '停止中',
        'stopped' => '已停止',
        'disabled' => '未启用',
        'error' => '启动失败',
        'unavailable' => '不可用',
        _ => state,
      };
    }
    return state;
  }

  String get easytier_setup_hint => _zh
      ? '节点在 Ares 进程内运行，只把这条连接的主机和端口走 EasyTier，其它应用不走 VPN。'
      : 'The node runs inside Ares and only this connection’s host and port use EasyTier. Other apps keep their normal network.';
}
