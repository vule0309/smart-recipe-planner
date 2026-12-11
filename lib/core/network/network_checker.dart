import 'dart:async';
import 'dart:io';

import '../config/supabase_config.dart';

/// Checks whether the device currently has network reachability for online-only actions.
abstract interface class NetworkChecker {
  Future<bool> hasConnection();
}

/// Checks whether a connection to the configured Supabase endpoint is possible.
class IoNetworkChecker implements NetworkChecker {
  const IoNetworkChecker({this.timeout = const Duration(seconds: 3)});

  final Duration timeout;

  @override
  Future<bool> hasConnection() async {
    final target = _resolveTarget();
    if (target == null) {
      return false;
    }
    Socket? socket;
    try {
      socket = await Socket.connect(target.host, target.port, timeout: timeout);
      return true;
    } on SocketException {
      return false;
    } on TimeoutException {
      return false;
    } catch (_) {
      return false;
    } finally {
      socket?.destroy();
    }
  }

  Uri? _resolveTarget() {
    if (SupabaseConfig.isConfigured) {
      final parsed = Uri.tryParse(SupabaseConfig.url);
      if (parsed != null && parsed.host.trim().isNotEmpty) {
        return parsed;
      }
    }
    return Uri.parse('https://supabase.co');
  }
}
