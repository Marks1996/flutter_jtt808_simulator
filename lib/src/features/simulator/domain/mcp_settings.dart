import 'package:equatable/equatable.dart';

/// Configuration for the embedded local Streamable HTTP MCP server.
/// Disabled by default so the app never opens a listening socket unexpectedly.
class McpSettings extends Equatable {
  const McpSettings({
    this.enabled = false,
    this.port = defaultPort,
    this.authToken = '',
  });

  static const int defaultPort = 18080;
  static const String defaultHost = '127.0.0.1';
  static const String defaultPath = '/mcp';

  final bool enabled;
  final int port;
  final String authToken;

  String get endpointUrl => 'http://$defaultHost:$port$defaultPath';

  String? get validationKey {
    if (port < 1 || port > 65535) return 'invalid_mcp_port';
    if (RegExp(r'\s').hasMatch(authToken)) return 'invalid_mcp_token';
    return null;
  }

  McpSettings copyWith({bool? enabled, int? port, String? authToken}) =>
      McpSettings(
        enabled: enabled ?? this.enabled,
        port: port ?? this.port,
        authToken: authToken ?? this.authToken,
      );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'port': port,
    'authToken': authToken,
  };

  factory McpSettings.fromJson(Map<String, Object?> json) {
    final settings = McpSettings(
      enabled: json['enabled'] as bool? ?? false,
      port: json['port'] as int? ?? defaultPort,
      authToken: json['authToken'] as String? ?? '',
    );
    if (settings.validationKey case final key?) throw FormatException(key);
    return settings;
  }

  @override
  List<Object?> get props => [enabled, port, authToken];
}
