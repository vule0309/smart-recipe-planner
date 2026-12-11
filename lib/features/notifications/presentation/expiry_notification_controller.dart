import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/ownership/owner_context_notifier.dart';
import '../../pantry/data/drift_pantry_repository.dart';
import '../../pantry/domain/ingredient.dart';
import '../../pantry/domain/pantry_lot.dart';
import '../../pantry/domain/pantry_summary.dart';
import '../../pantry/presentation/pantry_controller.dart';
import '../data/flutter_local_expiry_notification_gateway.dart';
import '../domain/expiry_notification_gateway.dart';
import '../domain/expiry_notification_planner.dart';

/// Provides the OS local notification gateway for expiry reminders.
final expiryNotificationGatewayProvider = Provider<ExpiryNotificationGateway>(
  (ref) => FlutterLocalExpiryNotificationGateway(),
);

/// Snapshot of local expiry notification permission and scheduled count.
class ExpiryNotificationState {
  const ExpiryNotificationState({
    this.permissionStatus = NotificationPermissionStatus.unsupported,
    this.scheduledCount = 0,
    this.isCheckingPermission = false,
  });

  final NotificationPermissionStatus permissionStatus;
  final int scheduledCount;
  final bool isCheckingPermission;

  ExpiryNotificationState copyWith({
    NotificationPermissionStatus? permissionStatus,
    int? scheduledCount,
    bool? isCheckingPermission,
  }) {
    return ExpiryNotificationState(
      permissionStatus: permissionStatus ?? this.permissionStatus,
      scheduledCount: scheduledCount ?? this.scheduledCount,
      isCheckingPermission: isCheckingPermission ?? this.isCheckingPermission,
    );
  }
}

/// Automatically synchronizes OS expiry notifications whenever pantry lots,
/// warning window days, or the active owner changes.
class ExpiryNotificationController extends Notifier<ExpiryNotificationState> {
  static const _planner = ExpiryNotificationPlanner();

  StreamSubscription<List<Ingredient>>? _ingredientsSub;
  StreamSubscription<List<PantryLot>>? _lotsSub;
  List<Ingredient>? _latestIngredients;
  List<PantryLot>? _latestLots;
  String? _subscribedOwnerId;
  String? _notificationOwnerId;
  bool _permissionCheckedOnce = false;
  int _syncToken = 0;
  Future<void> _notificationUpdates = Future<void>.value();

  @override
  ExpiryNotificationState build() {
    ref.onDispose(() {
      _syncToken++;
      _subscribedOwnerId = null;
      unawaited(_disposeSubscriptions());
    });

    final owner = ref.watch(ownerContextProvider);
    final warningDays = ref.watch(expiryWarningDaysProvider);

    if (owner == null) {
      unawaited(_disposeSubscriptions());
      _subscribedOwnerId = null;
      _notificationOwnerId = null;
      _latestIngredients = null;
      _latestLots = null;
      _queueCancellation();
      return (stateOrNull ?? const ExpiryNotificationState()).copyWith(
        scheduledCount: 0,
      );
    }

    if (_notificationOwnerId != null && _notificationOwnerId != owner.ownerId) {
      _queueCancellation();
    }
    _notificationOwnerId = owner.ownerId;

    if (!_permissionCheckedOnce) {
      _permissionCheckedOnce = true;
      unawaited(refreshPermission());
    }

    if (_subscribedOwnerId != owner.ownerId) {
      _subscribedOwnerId = owner.ownerId;
      _latestIngredients = null;
      _latestLots = null;
      _startWatchingPantry(owner.ownerId);
    } else if (_latestIngredients != null && _latestLots != null) {
      final count = _replanAndSync(warningDays: warningDays);
      return (stateOrNull ?? const ExpiryNotificationState()).copyWith(
        scheduledCount: count,
      );
    }

    return stateOrNull ?? const ExpiryNotificationState();
  }

  void _startWatchingPantry(String ownerId) {
    unawaited(_disposeSubscriptions());
    final repo = ref.read(pantryRepositoryProvider);
    _ingredientsSub = repo.watchIngredients().listen((ingredients) {
      if (!_isWatchingOwner(ownerId)) return;
      _latestIngredients = ingredients;
      _tryScheduleFromLatest();
    });
    _lotsSub = repo.watchLots().listen((lots) {
      if (!_isWatchingOwner(ownerId)) return;
      _latestLots = lots;
      _tryScheduleFromLatest();
    });
  }

  bool _isWatchingOwner(String ownerId) =>
      ref.mounted &&
      _subscribedOwnerId == ownerId &&
      ref.read(ownerContextProvider)?.ownerId == ownerId;

  void _tryScheduleFromLatest() {
    if (_latestIngredients == null || _latestLots == null) return;
    final warningDays = ref.read(expiryWarningDaysProvider);
    final count = _replanAndSync(warningDays: warningDays);
    state = state.copyWith(scheduledCount: count);
  }

  int _replanAndSync({required int warningDays}) {
    final ingredients = _latestIngredients ?? const [];
    final lots = _latestLots ?? const [];
    final lotsByIngredient = <String, List<PantryLot>>{};
    for (final lot in lots) {
      lotsByIngredient
          .putIfAbsent(lot.ingredientId, () => <PantryLot>[])
          .add(lot);
    }
    final summaries = ingredients
        .map(
          (ing) => IngredientPantrySummary(
            ingredient: ing,
            lots: lotsByIngredient[ing.id] ?? const [],
          ),
        )
        .toList(growable: false);

    final planned = _planner.plan(
      summaries: summaries,
      warningDays: warningDays,
      nowLocal: DateTime.now(),
    );
    _queueSchedule(planned);
    return planned.length;
  }

  Future<void> refreshPermission() async {
    final status = await ref
        .read(expiryNotificationGatewayProvider)
        .checkPermission();
    if (!ref.mounted) return;
    state = state.copyWith(permissionStatus: status);
  }

  Future<NotificationPermissionStatus> requestPermission() async {
    state = state.copyWith(isCheckingPermission: true);
    final gateway = ref.read(expiryNotificationGatewayProvider);
    final status = await gateway.requestPermission();
    if (!ref.mounted) return status;
    state = state.copyWith(
      permissionStatus: status,
      isCheckingPermission: false,
    );
    if (status == NotificationPermissionStatus.granted &&
        _latestIngredients != null &&
        _latestLots != null) {
      final count = _replanAndSync(
        warningDays: ref.read(expiryWarningDaysProvider),
      );
      state = state.copyWith(scheduledCount: count);
    }
    return status;
  }

  void _queueSchedule(List<ScheduledExpiryNotification> planned) {
    final token = ++_syncToken;
    final gateway = ref.read(expiryNotificationGatewayProvider);
    _queueUpdate(() async {
      if (token == _syncToken) {
        await gateway.syncScheduledNotifications(planned);
      }
    });
  }

  void _queueCancellation() {
    _syncToken++;
    final gateway = ref.read(expiryNotificationGatewayProvider);
    _queueUpdate(gateway.cancelAll);
  }

  void _queueUpdate(Future<void> Function() update) {
    // Complete any running OS update before applying a newer plan or sign-out cleanup.
    _notificationUpdates = _notificationUpdates.then((_) async {
      try {
        await update();
      } catch (_) {
        // A failed OS update must not prevent later updates or block the pantry.
      }
    });
  }

  Future<void> _disposeSubscriptions() async {
    final ingSub = _ingredientsSub;
    final lotSub = _lotsSub;
    _ingredientsSub = null;
    _lotsSub = null;
    await ingSub?.cancel();
    await lotSub?.cancel();
  }
}

final expiryNotificationControllerProvider =
    NotifierProvider<ExpiryNotificationController, ExpiryNotificationState>(
      ExpiryNotificationController.new,
    );
