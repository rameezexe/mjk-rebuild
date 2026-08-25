import 'dart:convert';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

/// Read-only cache for GET API responses. Lets the app show stale data when
/// connectivity is poor rather than showing a blank screen.
///
/// Purely additive — nothing is ever written here until the server responds
/// successfully, so the cache never contains partial or failed data.
class LocalCache {
  LocalCache._();
  static final LocalCache instance = LocalCache._();

  Database? _db;

  Future<void> init() async {
    _db = await openDatabase(
      join(await getDatabasesPath(), 'mjk_cache.db'),
      version: 1,
      onCreate: (db, _) => db.execute(
        'CREATE TABLE cache('
        'key TEXT PRIMARY KEY, '
        'value TEXT NOT NULL, '
        'updatedAt INTEGER NOT NULL'
        ')',
      ),
    );
  }

  Future<void> put(String key, dynamic value) async {
    await _db?.insert(
      'cache',
      {
        'key': key,
        'value': jsonEncode(value),
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<dynamic> get(String key) async {
    final rows = await _db?.query(
      'cache',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows == null || rows.isEmpty) return null;
    return jsonDecode(rows.first['value'] as String);
  }

  Future<DateTime?> updatedAt(String key) async {
    final rows = await _db?.query(
      'cache',
      columns: ['updatedAt'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows == null || rows.isEmpty) return null;
    final ms = rows.first['updatedAt'] as int?;
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  Future<void> clear() async => _db?.delete('cache');
}
