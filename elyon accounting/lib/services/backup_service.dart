import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/database/app_database.dart';

class BackupSummary {
  final DateTime createdAt;
  final Map<String, int> recordCounts;
  const BackupSummary(this.createdAt, this.recordCounts);
}

/// Full SQLite row snapshots with a SHA-256 integrity digest.
class BackupService {
  final AppDatabase db;
  BackupService(this.db);

  Future<List<String>> _tableNames() async {
    final rows = await db.rows("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name");
    return rows.map((row) => '${row['name']}').toList();
  }

  Future<Map<String, List<Map<String, Object?>>>> _readTables() async {
    final tables = await _tableNames();
    final content = <String, List<Map<String, Object?>>>{};
    for (final table in tables) {
      if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(table)) {
        throw StateError('اسم جدول غير صالح: $table');
      }
      content[table] = await db.rows('SELECT * FROM "$table"');
    }
    // sqlite_sequence stores the next AUTOINCREMENT value, including values
    // beyond the largest row ID after records have been deleted.
    final sequenceExists = await db.rows("SELECT name FROM sqlite_master WHERE type='table' AND name='sqlite_sequence'");
    if (sequenceExists.isNotEmpty) {
      content['sqlite_sequence'] = await db.rows('SELECT name,seq FROM sqlite_sequence');
    }
    return content;
  }

  Future<Map<String, Object?>> createPackage() async {
    final tables = await _readTables();
    final now = DateTime.now().toUtc();
    final manifest = <String, Object?>{
      'schema_version': db.schemaVersion,
      'app_version': '1.0.0+1',
      'created_at': now.toIso8601String(),
      'record_counts': {for (final entry in tables.entries) entry.key: entry.value.length},
    };
    final unsigned = <String, Object?>{
      'format': 'elyon-accounting-backup',
      'format_version': 1,
      'manifest': manifest,
      'tables': tables,
    };
    return {...unsigned, 'sha256': sha256.convert(utf8.encode(jsonEncode(unsigned))).toString()};
  }

  Future<BackupSummary> exportToFile(String path) async {
    final package = await createPackage();
    final bytes = utf8.encode(const JsonEncoder.withIndent('  ').convert(package));
    final file = File(path);
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsBytes(bytes, flush: true);
    await temporary.rename(file.path);
    final manifest = Map<String, dynamic>.from(package['manifest'] as Map);
    return BackupSummary(DateTime.parse('${manifest['created_at']}'), {
      for (final entry in (manifest['record_counts'] as Map).entries)
        '${entry.key}': (entry.value as num).toInt(),
    });
  }

  Future<String> createPreRestoreBackup() async {
    final root = await getApplicationDocumentsDirectory();
    final folder = Directory(p.join(root.path, 'Elyon Accounting', 'backups'));
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
    final path = p.join(folder.path, 'pre_restore_backup_$stamp.json');
    await exportToFile(path);
    return path;
  }

  Future<BackupSummary> inspect(Uint8List bytes) async {
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map) throw const FormatException('ملف النسخة ليس بصيغة صحيحة.');
    final package = Map<String, dynamic>.from(decoded);
    if (package['format'] != 'elyon-accounting-backup' || package['format_version'] != 1) {
      throw const FormatException('صيغة النسخة الاحتياطية غير مدعومة.');
    }
    final suppliedHash = package.remove('sha256');
    if (suppliedHash is! String || suppliedHash.length != 64) {
      throw const FormatException('بصمة الملف غير موجودة أو غير صالحة.');
    }
    final expectedHash = sha256.convert(utf8.encode(jsonEncode(package))).toString();
    if (suppliedHash != expectedHash) throw const FormatException('فشل التحقق من SHA-256؛ الملف تالف أو تم تغييره.');
    final manifestRaw = package['manifest'];
    final tablesRaw = package['tables'];
    if (manifestRaw is! Map || tablesRaw is! Map) throw const FormatException('محتوى النسخة ناقص.');
    final manifest = Map<String, dynamic>.from(manifestRaw);
    if (manifest['schema_version'] != db.schemaVersion) {
      throw FormatException('إصدار المخطط ${manifest['schema_version']} غير متوافق مع هذا التطبيق (${db.schemaVersion}).');
    }
    final tables = <String, List<Map<String, Object?>>>{};
    for (final entry in tablesRaw.entries) {
      if (entry.key is! String || entry.value is! List) throw const FormatException('جدول غير صالح داخل النسخة.');
      tables[entry.key as String] = (entry.value as List).map((row) {
        if (row is! Map) throw const FormatException('سجل غير صالح داخل النسخة.');
        return Map<String, Object?>.from(row);
      }).toList();
    }
    final liveTables = (await _tableNames()).toSet();
    final backupTables = tables.keys.where((name) => name != 'sqlite_sequence').toSet();
    if (liveTables.length != backupTables.length || !liveTables.containsAll(backupTables)) {
      throw const FormatException('جداول النسخة لا تطابق قاعدة البيانات الحالية.');
    }
    final counts = manifest['record_counts'];
    if (counts is! Map) throw const FormatException('أعداد السجلات غير موجودة في البيان.');
    for (final entry in tables.entries) {
      if ((counts[entry.key] as num?)?.toInt() != entry.value.length) {
        throw FormatException('عدد السجلات لا يطابق البيان في ${entry.key}.');
      }
    }
    return BackupSummary(DateTime.parse('${manifest['created_at']}'), {
      for (final entry in counts.entries) '${entry.key}': (entry.value as num).toInt(),
    });
  }

  Future<BackupSummary> restore(Uint8List bytes) async {
    // Validate before producing a safety copy or opening a write transaction.
    final summary = await inspect(bytes);
    final package = Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);
    final tablesRaw = Map<String, dynamic>.from(package['tables'] as Map);
    final tables = <String, List<Map<String, Object?>>>{
      for (final entry in tablesRaw.entries)
        entry.key: (entry.value as List).map((row) => Map<String, Object?>.from(row as Map)).toList(),
    };
    await createPreRestoreBackup();
    final names = await _tableNames();
    final order = await _dependencyOrder(names);
    await db.transaction(() async {
      await db.customStatement('PRAGMA defer_foreign_keys = ON');
      for (final table in order.reversed) {
        await db.customStatement('DELETE FROM "$table"');
      }
      if (tables.containsKey('sqlite_sequence')) {
        await db.customStatement('DELETE FROM sqlite_sequence');
      }
      for (final table in order) {
        final records = tables[table] ?? const <Map<String, Object?>>[];
        for (final record in records) {
          final columns = record.keys.toList();
          if (columns.isEmpty) continue;
          if (columns.any((column) => !RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$').hasMatch(column))) {
            throw const FormatException('اسم عمود غير صالح في النسخة.');
          }
          final quoted = columns.map((column) => '"$column"').join(',');
          final marks = List.filled(columns.length, '?').join(',');
          await db.customStatement('INSERT INTO "$table" ($quoted) VALUES ($marks)', columns.map((column) => record[column]).toList());
        }
      }
      for (final row in tables['sqlite_sequence'] ?? const <Map<String, Object?>>[]) {
        final name = '${row['name']}';
        final sequence = row['seq'];
        await db.customStatement('UPDATE sqlite_sequence SET seq=? WHERE name=?', [sequence, name]);
        final present = await db.rows('SELECT 1 present FROM sqlite_sequence WHERE name=? LIMIT 1', [Variable(name)]);
        if (present.isEmpty) {
          await db.customStatement('INSERT INTO sqlite_sequence(name,seq) VALUES(?,?)', [name, sequence]);
        }
      }
    });
    return summary;
  }

  Future<List<String>> _dependencyOrder(List<String> tables) async {
    final children = <String, Set<String>>{for (final table in tables) table: {}};
    final indegree = <String, int>{for (final table in tables) table: 0};
    for (final child in tables) {
      final foreignKeys = await db.rows('PRAGMA foreign_key_list("$child")');
      for (final fk in foreignKeys) {
        final parent = '${fk['table']}';
        if (!children.containsKey(parent) || parent == child || children[parent]!.contains(child)) continue;
        children[parent]!.add(child);
        indegree[child] = indegree[child]! + 1;
      }
    }
    final ready = tables.where((table) => indegree[table] == 0).toList()..sort();
    final order = <String>[];
    while (ready.isNotEmpty) {
      final table = ready.removeAt(0);
      order.add(table);
      for (final child in children[table]!) {
        indegree[child] = indegree[child]! - 1;
        if (indegree[child] == 0) ready.add(child);
      }
      ready.sort();
    }
    if (order.length != tables.length) throw StateError('تعذر ترتيب علاقات الجداول للاستعادة.');
    return order;
  }
}
