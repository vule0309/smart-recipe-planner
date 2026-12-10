import 'package:drift_flutter/drift_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../utils/id_generator.dart';
import 'app_database.dart';

final idGeneratorProvider = Provider<IdGenerator>((ref) {
  return UuidV4Generator();
});

final appDatabaseProvider = Provider<AppDatabase>((ref) {
  final db = AppDatabase(driftDatabase(name: 'smart_recipe_planner'));
  ref.onDispose(db.close);
  return db;
});
