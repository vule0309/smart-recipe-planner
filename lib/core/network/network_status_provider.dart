import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'network_checker.dart';

final networkCheckerProvider = Provider<NetworkChecker>((ref) {
  return const IoNetworkChecker();
});

/// Refreshes reachability while the app is in use, including after reconnecting.
final networkStatusProvider = StreamProvider.autoDispose<bool>((ref) async* {
  final checker = ref.watch(networkCheckerProvider);
  yield await checker.hasConnection();
  yield* Stream<void>.periodic(const Duration(seconds: 15))
      .asyncMap((_) => checker.hasConnection());
});
