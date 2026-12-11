import 'dart:async';
import 'dart:io';

import '../config/supabase_config.dart';

/// Checks whether the device currently has network reachability for online-only actions.
abstract interface class NetworkChecker {
  Future<bool> hasConnection();
}

/// Default `dart:io` DNS lookup checker targeting the configured Supabase host.
class IoNetworkChecker implements NetworkChecker {
  const IoNetworkChecker({this.timeout = const Duration(seconds: 3)});

  final Duration timeout;

  @override
  Future<bool> hasConnection() async {
    final host = _resolveTargetHost();
    if (host == null) {
      return false;
    }
    try {
      final addresses = await InternetAddress.lookup(host).timeout(timeout);
      return addresses.any((addr) => addr.rawAddress.isNotEmpty);
    } on SocketException {
      return false;
    } on TimeoutException {
      return false;
    } catch (_) {
      return false;
    }
  }

  String? _resolveTargetHost() {
    if (SupabaseConfig.isConfigured) {
      final parsed = Uri.tryParse(SupabaseConfig.url);
      if (parsed != null && parsed.host.trim().isNotEmpty) {
        return parsed.host.trim();
      }
    }
    return 'supabase.co';
  }
}
