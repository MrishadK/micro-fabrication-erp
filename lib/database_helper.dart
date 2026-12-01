import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';
import 'package:excel/excel.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  static const String _dbName = 'fab_shop_pro.db';
  // Version 14: added locked_daily_wage to worker_attendance
  // Version 15: added note to worker_attendance
  // Version 16: decouple ghost piece work from non-existent jobs & support job_id
  static const int _dbVersion = 16;

  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB(_dbName);
    return _database!;
  }

  Future<Database> _initDB(String fileName) async {
    if (kIsWeb) {
      databaseFactory = databaseFactoryFfiWeb;
      return await openDatabase(
        fileName,
        version: _dbVersion,
        onCreate: _createDB,
        onUpgrade: _onUpgrade,
        onConfigure: _onConfigure,
      );
    }
    if (Platform.isWindows || Platform.isLinux) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dir = await getApplicationDocumentsDirectory();
    final dbFolder = Directory(join(dir.path, 'FabManager'));
    if (!await dbFolder.exists()) await dbFolder.create(recursive: true);

    return await openDatabase(
      join(dbFolder.path, fileName),
      version: _dbVersion,
      onConfigure: _onConfigure,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> close() async {
    final db = _database;
    if (db != null) {
      await db.close();
      _database = null;
    }
  }

  /// Opens an isolated in-memory database with the full schema for tests.
  @visibleForTesting
  Future<Database> openInMemoryForTest() async {
    await close();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: _dbVersion,
        onConfigure: _onConfigure,
        onCreate: _createDB,
        onUpgrade: _onUpgrade,
      ),
    );
    _database = db;
    return db;
  }

  Future _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  Future _createDB(Database db, int version) async {
    // --- JOBS TABLE (Now explicitly storing deductions) ---
    await db.execute('''
      CREATE TABLE jobs (
        id INTEGER PRIMARY KEY AUTOINCREMENT, 
        bill_no TEXT, client_name TEXT, client_place TEXT, client_phone TEXT, 
        material_brought TEXT, qty_given INTEGER, product_type TEXT, 
        target_qty INTEGER, items TEXT, work_details TEXT, total_cost REAL, 
        discount REAL DEFAULT 0.0, 
        scrap_value REAL DEFAULT 0.0, 
        advance_paid REAL DEFAULT 0.0,
        created_at TEXT, deadline_date TEXT, completed_at TEXT, status TEXT
      )
    ''');

    // --- DELIVERIES TABLE ---
    await db.execute('''
      CREATE TABLE deliveries (
        id INTEGER PRIMARY KEY AUTOINCREMENT, 
        job_id INTEGER, item_name TEXT, qty_delivered INTEGER, delivery_date TEXT, 
        FOREIGN KEY(job_id) REFERENCES jobs(id) ON DELETE CASCADE
      )
    ''');

    // --- CLIENT PAYMENTS TABLE ---
    await db.execute('''
      CREATE TABLE payments (
        id INTEGER PRIMARY KEY AUTOINCREMENT, 
        job_id INTEGER, amount REAL, payment_date TEXT, notes TEXT, 
        FOREIGN KEY(job_id) REFERENCES jobs(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('CREATE TABLE drafts (key TEXT PRIMARY KEY, value TEXT)');

    // --- WORKER TABLES ---
    await _createWorkerTables(db);
  }

  Future _createWorkerTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS workers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT,
        rate REAL,
        wage_type TEXT DEFAULT 'daily',
        ot_type TEXT,
        ot_val REAL,
        piece_items TEXT DEFAULT '[]',
        employee_phone TEXT DEFAULT '',
        status TEXT DEFAULT 'Active',
        employee_number INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS worker_attendance (
        worker_id INTEGER,
        date TEXT,
        overtime_hours REAL DEFAULT 0.0,
        work_fraction REAL DEFAULT 1.0,
        pieces REAL DEFAULT 0.0,
        tasks TEXT DEFAULT '[]', 
        locked_daily_wage REAL DEFAULT 0.0,
        note TEXT DEFAULT '',
        PRIMARY KEY (worker_id, date),
        FOREIGN KEY(worker_id) REFERENCES workers(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS worker_payments (
        worker_id INTEGER,
        week_start_date TEXT,
        amount REAL,
        paid_date TEXT,
        PRIMARY KEY (worker_id, week_start_date),
        FOREIGN KEY(worker_id) REFERENCES workers(id) ON DELETE CASCADE
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS worker_payment_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        worker_id INTEGER,
        week_start_date TEXT,
        amount REAL,
        paid_date TEXT,
        FOREIGN KEY(worker_id) REFERENCES workers(id) ON DELETE CASCADE
      )
    ''');
  }

  Future _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      try {
        await db.execute("ALTER TABLE jobs ADD COLUMN bill_no TEXT");
      } catch (_) {}
    }
    if (oldVersion < 3) {
      try {
        await db.execute("ALTER TABLE deliveries ADD COLUMN item_name TEXT");
      } catch (_) {}
    }
    if (oldVersion < 4) {
      await _createWorkerTables(db);
    }
    if (oldVersion < 5) {
      try {
        await db.execute(
          "ALTER TABLE worker_attendance ADD COLUMN work_fraction REAL DEFAULT 1.0",
        );
      } catch (_) {}
    }
    if (oldVersion < 6) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS worker_payments (
          worker_id INTEGER,
          week_start_date TEXT,
          amount REAL,
          paid_date TEXT,
          PRIMARY KEY (worker_id, week_start_date),
          FOREIGN KEY(worker_id) REFERENCES workers(id) ON DELETE CASCADE
        )
      ''');
    }
    if (oldVersion < 7) {
      try {
        await db.execute(
          "ALTER TABLE workers ADD COLUMN wage_type TEXT DEFAULT 'daily'",
        );
        await db.execute(
          "ALTER TABLE worker_attendance ADD COLUMN pieces REAL DEFAULT 0.0",
        );
      } catch (_) {}
    }
    if (oldVersion < 8) {
      try {
        await db.execute(
          "ALTER TABLE worker_attendance ADD COLUMN tasks TEXT DEFAULT '[]'",
        );
      } catch (_) {}
    }
    if (oldVersion < 9) {
      try {
        await db.execute(
          "ALTER TABLE workers ADD COLUMN piece_items TEXT DEFAULT '[]'",
        );
      } catch (_) {}
    }
    if (oldVersion < 10) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS worker_payment_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          worker_id INTEGER,
          week_start_date TEXT,
          amount REAL,
          paid_date TEXT,
          FOREIGN KEY(worker_id) REFERENCES workers(id) ON DELETE CASCADE
        )
      ''');
      try {
        await db.execute('''
          INSERT INTO worker_payment_history (worker_id, week_start_date, amount, paid_date)
          SELECT worker_id, week_start_date, amount, paid_date FROM worker_payments
        ''');
      } catch (_) {}
    }
    // Version 11 Migration: Add the missing financial deduction columns
    if (oldVersion < 11) {
      try {
        await db.execute(
          "ALTER TABLE jobs ADD COLUMN discount REAL DEFAULT 0.0",
        );
        await db.execute(
          "ALTER TABLE jobs ADD COLUMN scrap_value REAL DEFAULT 0.0",
        );
        await db.execute(
          "ALTER TABLE jobs ADD COLUMN advance_paid REAL DEFAULT 0.0",
        );
      } catch (_) {}
    }
    // Version 12 Migration: Add employee_phone and status to workers
    if (oldVersion < 12) {
      try {
        await db.execute(
          "ALTER TABLE workers ADD COLUMN employee_phone TEXT DEFAULT ''",
        );
      } catch (_) {}
      try {
        await db.execute(
          "ALTER TABLE workers ADD COLUMN status TEXT DEFAULT 'Active'",
        );
      } catch (_) {}
    }
    // Version 13 Migration: Add employee_number to workers and backfill existing
    if (oldVersion < 13) {
      try {
        await db.execute(
          "ALTER TABLE workers ADD COLUMN employee_number INTEGER",
        );
        // Backfill existing records
        final List<Map<String, dynamic>> existingWorkers = await db.query(
          'workers',
          orderBy: 'id ASC',
        );
        int currentNumber = 1;
        for (final worker in existingWorkers) {
          await db.update(
            'workers',
            {'employee_number': currentNumber},
            where: 'id = ?',
            whereArgs: [worker['id']],
          );
          currentNumber++;
        }
      } catch (e) {
        debugPrint("Version 13 Migration Error: $e");
      }
    }
    // Version 14 Migration: Add locked_daily_wage and backfill it
    if (oldVersion < 14) {
      try {
        await db.execute(
          "ALTER TABLE worker_attendance ADD COLUMN locked_daily_wage REAL DEFAULT 0.0",
        );
        await db.execute('''
          UPDATE worker_attendance 
          SET locked_daily_wage = (SELECT rate FROM workers WHERE workers.id = worker_attendance.worker_id)
        ''');
      } catch (e) {
        debugPrint("Version 14 Migration Error: $e");
      }
    }
    // Version 15 Migration: Add optional note column
    if (oldVersion < 15) {
      try {
        await db.execute(
          "ALTER TABLE worker_attendance ADD COLUMN note TEXT DEFAULT ''",
        );
      } catch (e) {
        debugPrint("Version 15 Migration Error: $e");
      }
    }
    // Version 16 Migration: Unlink ghost piece-work tasks from deleted/non-existent jobs
    if (oldVersion < 16) {
      try {
        final jobs = await db.query('jobs', columns: ['id', 'bill_no']);
        final existingJobIds = <int>{};
        final existingBillNos = <String>{};
        for (final j in jobs) {
          final id = (j['id'] as num?)?.toInt();
          if (id != null) existingJobIds.add(id);
          final bill = (j['bill_no'] ?? '').toString().trim().toLowerCase();
          if (bill.isNotEmpty) existingBillNos.add(bill);
        }

        final attRows = await db.query(
          'worker_attendance',
          columns: ['worker_id', 'date', 'tasks'],
          where: "tasks IS NOT NULL AND tasks != '[]'",
        );
        for (final row in attRows) {
          try {
            final tasks = jsonDecode(row['tasks'] as String);
            if (tasks is! List) continue;
            bool changed = false;
            for (final t in tasks) {
              if (t is! Map) continue;
              final tJobId = (t['job_id'] as num?)?.toInt();
              final tPageNo =
                  (t['page_no'] ?? '').toString().trim().toLowerCase();
              if (tPageNo.isEmpty && tJobId == null) continue;

              bool hasMatchingJob = false;
              if (tJobId != null && existingJobIds.contains(tJobId)) {
                hasMatchingJob = true;
              } else if (tJobId == null && tPageNo.isNotEmpty) {
                if (existingBillNos.contains(tPageNo) ||
                    existingJobIds.contains(int.tryParse(tPageNo))) {
                  hasMatchingJob = true;
                }
              }

              if (!hasMatchingJob) {
                t['job_id'] = null;
                t['page_no'] = '';
                t['client_name'] = null;
                changed = true;
              }
            }
            if (changed) {
              await db.update(
                'worker_attendance',
                {'tasks': jsonEncode(tasks)},
                where: 'worker_id = ? AND date = ?',
                whereArgs: [row['worker_id'], row['date']],
              );
            }
          } catch (_) {}
        }
      } catch (e) {
        debugPrint("Version 16 Migration Error: $e");
      }
    }
  }

  // ====================================================
  //               WORKER MANAGEMENT LOGIC
  // ====================================================

  Future<int> getMaxEmployeeNumber() async {
    final db = await instance.database;
    final result = await db.rawQuery(
      'SELECT MAX(employee_number) as max_num FROM workers',
    );
    if (result.isNotEmpty && result.first['max_num'] != null) {
      return (result.first['max_num'] as num).toInt();
    }
    return 0;
  }

  Future<int> saveWorker(Map<String, dynamic> worker) async {
    final db = await instance.database;
    String pieceItemsJson = jsonEncode(worker['piece_items'] ?? []);

    if (worker['id'] != null && worker['id'] is int) {
      final Map<String, dynamic> updateData = {
        'name': worker['name'],
        'rate': worker['rate'],
        'wage_type': worker['wage_type'] ?? 'daily',
        'ot_type': worker['ot_type'],
        'ot_val': worker['ot_val'],
        'piece_items': pieceItemsJson,
        'employee_phone': worker['employee_phone'] ?? '',
        'status': worker['status'] ?? 'Active',
      };
      if (worker.containsKey('employee_number')) {
        updateData['employee_number'] = worker['employee_number'];
      }
      await db.update(
        'workers',
        updateData,
        where: 'id = ?',
        whereArgs: [worker['id']],
      );
      return worker['id'];
    } else {
      // For new workers, ensure they have an employee_number
      int newEmpNum =
          worker['employee_number'] ?? ((await getMaxEmployeeNumber()) + 1);
      return await db.insert('workers', {
        'name': worker['name'],
        'rate': worker['rate'],
        'wage_type': worker['wage_type'] ?? 'daily',
        'ot_type': worker['ot_type'],
        'ot_val': worker['ot_val'],
        'piece_items': pieceItemsJson,
        'employee_phone': worker['employee_phone'] ?? '',
        'status': worker['status'] ?? 'Active',
        'employee_number': newEmpNum,
      });
    }
  }

  Future<void> deleteWorker(int id) async {
    final db = await instance.database;
    await db.delete('workers', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> updateWorkerAttendance(
    int workerId,
    List<Map<String, dynamic>> attendanceData,
  ) async {
    final db = await instance.database;
    await db.transaction((txn) async {
      await txn.delete(
        'worker_attendance',
        where: 'worker_id = ?',
        whereArgs: [workerId],
      );
      final batch = txn.batch();

      for (var entry in attendanceData) {
        batch.insert('worker_attendance', {
          'worker_id': workerId,
          'date': entry['date'],
          'work_fraction': entry['fraction'] ?? 1.0,
          'overtime_hours': entry['ot'] ?? 0.0,
          'pieces': entry['pieces'] ?? 0.0,
          'tasks': jsonEncode(entry['tasks'] ?? []),
          'locked_daily_wage': entry['locked_daily_wage'] ?? 0.0,
          'note': entry['note'] ?? '',
        });
      }
      await batch.commit(noResult: true);
    });
  }

  Future<List<Map<String, dynamic>>> getWorkersWithAttendance() async {
    final db = await instance.database;
    final workers = await db.query('workers');
    if (workers.isEmpty) return [];

    List<Map<String, dynamic>> result = [];
    for (var w in workers) {
      int id = w['id'] as int;
      final attRows = await db.query(
        'worker_attendance',
        where: 'worker_id = ?',
        whereArgs: [id],
      );

      Map<String, dynamic> attendanceMap = {};

      for (var row in attRows) {
        String date = row['date'] as String;
        double ot = (row['overtime_hours'] as num?)?.toDouble() ?? 0.0;
        double frac = (row['work_fraction'] as num?)?.toDouble() ?? 1.0;
        double pieces = (row['pieces'] as num?)?.toDouble() ?? 0.0;
        double lockedWage =
            (row['locked_daily_wage'] as num?)?.toDouble() ?? 0.0;
        final String note = (row['note'] as String?) ?? '';
        List<dynamic> tasksList = [];
        try {
          if (row['tasks'] != null) {
            tasksList = jsonDecode(row['tasks'] as String);
          }
        } catch (_) {}

        attendanceMap[date] = {
          'fraction': frac,
          'ot': ot,
          'pieces': pieces,
          'tasks': tasksList,
          'locked_daily_wage': lockedWage,
          'note': note,
        };
      }

      List<dynamic> pItems = [];
      try {
        if (w['piece_items'] != null) {
          pItems = jsonDecode(w['piece_items'] as String);
        }
      } catch (_) {}

      result.add({
        'id': id,
        'name': w['name'],
        'rate': w['rate'],
        'wage_type': w['wage_type'] ?? 'daily',
        'ot_type': w['ot_type'],
        'ot_val': w['ot_val'],
        'piece_items': pItems,
        'employee_phone': w['employee_phone'] ?? '',
        'status': w['status'] ?? 'Active',
        'employee_number':
            w['employee_number'], // include so UI can show/lock it
        'attendance_data': attendanceMap,
      });
    }
    return result;
  }

  // --- WEEKLY PAYMENTS LEDGER ---

  Future<void> markWeeklyPayment(
    int workerId,
    String weekStart,
    double amount, {
    String? paidDate,
  }) async {
    final db = await instance.database;
    await db.insert('worker_payment_history', {
      'worker_id': workerId,
      'week_start_date': weekStart,
      'amount': amount,
      'paid_date': paidDate ?? DateTime.now().toIso8601String(),
    });
  }

  Future<void> deleteSinglePayment(int paymentId) async {
    final db = await instance.database;
    await db.delete(
      'worker_payment_history',
      where: 'id = ?',
      whereArgs: [paymentId],
    );
  }

  Future<void> unmarkWeeklyPayment(int workerId, String weekStart) async {
    final db = await instance.database;
    await db.delete(
      'worker_payment_history',
      where: 'worker_id = ? AND week_start_date = ?',
      whereArgs: [workerId, weekStart],
    );
  }

  Future<Map<int, List<Map<String, dynamic>>>> getWeeklyPaymentStatus(
    String weekStart,
  ) async {
    final db = await instance.database;
    final res = await db.query(
      'worker_payment_history',
      where: 'week_start_date = ?',
      whereArgs: [weekStart],
      orderBy: 'paid_date ASC',
    );

    Map<int, List<Map<String, dynamic>>> map = {};
    for (var row in res) {
      int wId = row['worker_id'] as int;
      if (!map.containsKey(wId)) map[wId] = [];
      map[wId]!.add(row);
    }
    return map;
  }

  // ====================================================
  //                 JOB MANAGEMENT LOGIC
  // ====================================================

  Future<String> generateNextBillNumber() async {
    final db = await instance.database;
    final result = await db.rawQuery(
      "SELECT MAX(CAST(bill_no AS INTEGER)) as max_val FROM jobs",
    );
    int maxBill = 0;
    if (result.isNotEmpty) {
      maxBill = (result.first['max_val'] as int?) ?? 0;
    }
    return (maxBill + 1).toString();
  }

  Future<void> addDelivery(
    int jobId,
    String itemName,
    int qty, {
    String? date,
  }) async {
    final db = await instance.database;
    await db.transaction((txn) async {
      await txn.insert('deliveries', {
        'job_id': jobId,
        'item_name': itemName,
        'qty_delivered': qty,
        'delivery_date': date ?? DateTime.now().toIso8601String(),
      });
      await _checkJobCompletion(txn, jobId);
    });
  }

  Future<List<Map<String, dynamic>>> getJobDeliveries(int jobId) async {
    final db = await instance.database;
    return await db.query(
      'deliveries',
      where: 'job_id = ?',
      whereArgs: [jobId],
      orderBy: 'delivery_date DESC',
    );
  }

  Future<void> updateDeliveryDate(int deliveryId, String newDate) async {
    final db = await instance.database;
    await db.transaction((txn) async {
      await txn.update(
        'deliveries',
        {'delivery_date': newDate},
        where: 'id = ?',
        whereArgs: [deliveryId],
      );
      final delRes = await txn.query(
        'deliveries',
        columns: ['job_id'],
        where: 'id = ?',
        whereArgs: [deliveryId],
      );
      if (delRes.isNotEmpty) {
        int jobId = delRes.first['job_id'] as int;
        await _checkJobCompletion(txn, jobId);
      }
    });
  }

  Future<void> deleteDelivery(int deliveryId) async {
    final db = await instance.database;
    await db.transaction((txn) async {
      final delRes = await txn.query(
        'deliveries',
        columns: ['job_id'],
        where: 'id = ?',
        whereArgs: [deliveryId],
      );
      await txn.delete('deliveries', where: 'id = ?', whereArgs: [deliveryId]);
      if (delRes.isNotEmpty) {
        int jobId = delRes.first['job_id'] as int;
        await _checkJobCompletion(txn, jobId);
      }
    });
  }

  Future<Map<String, int>> getItemDeliveryStats(int jobId) async {
    final db = await instance.database;
    final res = await db.rawQuery(
      "SELECT COALESCE(item_name, 'Unknown') as item_name, SUM(qty_delivered) as total FROM deliveries WHERE job_id = ? GROUP BY item_name",
      [jobId],
    );
    Map<String, int> stats = {};
    for (var row in res) {
      stats[row['item_name'] as String] = (row['total'] as int);
    }
    return stats;
  }

  Future<void> _checkJobCompletion(Transaction txn, int jobId) async {
    final jobRes = await txn.query(
      'jobs',
      columns: ['items'],
      where: 'id = ?',
      whereArgs: [jobId],
    );
    if (jobRes.isEmpty) return;
    try {
      final json = jsonDecode(jobRes.first['items'] as String);
      List<dynamic> outList = json['out'] ?? [];
      if (outList.isEmpty) return;
      final delRes = await txn.rawQuery(
        "SELECT COALESCE(item_name, 'Unknown') as item_name, SUM(qty_delivered) as total FROM deliveries WHERE job_id = ? GROUP BY item_name",
        [jobId],
      );
      Map<String, int> deliveredMap = {};
      for (var row in delRes) {
        deliveredMap[row['item_name'] as String] = (row['total'] as int);
      }
      bool allDone = true;
      for (var item in outList) {
        if ((deliveredMap[item['name']] ?? 0) < item['qty']) {
          allDone = false;
          break;
        }
      }

      String? completedDate;
      if (allDone) {
        final maxDelRes = await txn.rawQuery(
          "SELECT MAX(delivery_date) as max_date FROM deliveries WHERE job_id = ?",
          [jobId],
        );
        if (maxDelRes.isNotEmpty && maxDelRes.first['max_date'] != null) {
          completedDate = maxDelRes.first['max_date'] as String;
        } else {
          completedDate = DateTime.now().toIso8601String();
        }
      }

      await txn.update(
        'jobs',
        {'status': allDone ? 'Done' : 'Ongoing', 'completed_at': completedDate},
        where: 'id = ?',
        whereArgs: [jobId],
      );
    } catch (_) {}
  }

  Future<int> createJob(Map<String, dynamic> row) async {
    final db = await instance.database;
    return await db.insert('jobs', row);
  }

  Future<int> updateJob(Map<String, dynamic> row) async {
    final db = await instance.database;
    return await db.update(
      'jobs',
      row,
      where: 'id = ?',
      whereArgs: [row['id']],
    );
  }

  Future<int> deleteJob(int id) async {
    final db = await instance.database;
    return await db.transaction((txn) async {
      await txn.delete('deliveries', where: 'job_id = ?', whereArgs: [id]);
      await txn.delete('payments', where: 'job_id = ?', whereArgs: [id]);

      // Unlink piece-work tasks in worker_attendance that pointed to this job
      final jobRows = await txn.query(
        'jobs',
        columns: ['id', 'bill_no'],
        where: 'id = ?',
        whereArgs: [id],
      );
      if (jobRows.isNotEmpty) {
        final billNo =
            (jobRows.first['bill_no'] ?? '').toString().trim().toLowerCase();
        final attRows = await txn.query(
          'worker_attendance',
          columns: ['worker_id', 'date', 'tasks'],
          where: "tasks IS NOT NULL AND tasks != '[]'",
        );
        for (final row in attRows) {
          try {
            final tasks = jsonDecode(row['tasks'] as String);
            if (tasks is! List) continue;
            bool changed = false;
            for (final t in tasks) {
              if (t is! Map) continue;
              final tJobId = (t['job_id'] as num?)?.toInt();
              final tPageNo =
                  (t['page_no'] ?? '').toString().trim().toLowerCase();
              if (tJobId == id ||
                  (tJobId == null &&
                      billNo.isNotEmpty &&
                      tPageNo == billNo)) {
                t['job_id'] = null;
                t['page_no'] = '';
                t['client_name'] = null;
                changed = true;
              }
            }
            if (changed) {
              await txn.update(
                'worker_attendance',
                {'tasks': jsonEncode(tasks)},
                where: 'worker_id = ? AND date = ?',
                whereArgs: [row['worker_id'], row['date']],
              );
            }
          } catch (_) {}
        }
      }

      return await txn.delete('jobs', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> updateStatus(
    int id,
    String s, {
    String? completedAt,
    bool clearCompletedAt = false,
  }) async {
    final db = await instance.database;
    String? resolvedCompletedAt = completedAt;
    if (resolvedCompletedAt == null && !clearCompletedAt) {
      if (s == 'Ready' || s == 'Done') {
        final existing = await db.query(
          'jobs',
          columns: ['completed_at'],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        final existingDate = existing.isNotEmpty
            ? existing.first['completed_at']?.toString().trim()
            : null;
        resolvedCompletedAt =
            (existingDate != null && existingDate.isNotEmpty)
                ? existingDate
                : (s == 'Done' ? DateTime.now().toIso8601String() : null);
      } else {
        resolvedCompletedAt = null;
      }
    }
    await db.update(
      'jobs',
      {
        'status': s,
        'completed_at': clearCompletedAt ? null : resolvedCompletedAt,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Extracts the ordered output product quantity from a job row, falling back
  /// to the serialized `items['out']` sum when `target_qty` is absent or zero.
  static int extractJobTargetQty(Map<String, dynamic> job) {
    final direct = (job['target_qty'] as num?)?.toInt() ?? 0;
    if (direct > 0) return direct;
    final rawItems = job['items']?.toString() ?? '';
    if (!rawItems.startsWith('{')) return 0;
    try {
      final decoded = jsonDecode(rawItems);
      final outList = (decoded is Map ? decoded['out'] : null) as List?;
      if (outList == null) return 0;
      int sum = 0;
      for (final item in outList) {
        if (item is Map) {
          sum += (item['qty'] as num?)?.toInt() ?? 0;
        }
      }
      return sum;
    } catch (_) {
      return 0;
    }
  }

  /// Returns the canonical bill/job key used to link piece-work tasks to a job.
  static String resolveJobBillKey(Map<String, dynamic> job) {
    final billNo = (job['bill_no'] ?? '').toString().trim();
    if (billNo.isNotEmpty) return billNo;
    return (job['id'] ?? '').toString().trim();
  }

  /// Formats a piece quantity without trailing `.0` when whole.
  static String formatPieceQty(double v) =>
      v % 1 == 0 ? v.toInt().toString() : v.toStringAsFixed(1);

  /// Formats a piece rate without trailing `.0` while preserving exact decimals.
  static String formatPieceRate(double rate) =>
      rate % 1 == 0 ? rate.toInt().toString() : rate.toString();

  static void _collectPieceTaskEntries(
    Map<String, Map<String, dynamic>> byKey,
    Iterable<dynamic> items,
  ) {
    for (final raw in items) {
      if (raw is! Map) continue;
      final name = (raw['name'] ?? '').toString().trim();
      final rate = (raw['rate'] as num?)?.toDouble() ?? 0.0;
      if (name.isEmpty || rate <= 0) continue;
      final key = name.toLowerCase();
      byKey.putIfAbsent(key, () => {'name': name, 'rate': rate});
    }
  }

  /// Builds a deduplicated list of `{name, rate}` piece tasks ordered by priority:
  /// worker presets, active day tasks, in-memory attendance, worker DB history,
  /// other workers' DB history, and other workers' presets.
  static List<Map<String, dynamic>> buildPieceTaskCatalog({
    Iterable<dynamic> predefinedItems = const [],
    Iterable<dynamic> currentDayTasks = const [],
    Map<String, dynamic> attendanceMap = const {},
    Iterable<dynamic> savedWorkerTasks = const [],
    Iterable<dynamic> savedOtherWorkerTasks = const [],
    Iterable<dynamic> otherWorkerPredefinedItems = const [],
  }) {
    final Map<String, Map<String, dynamic>> byKey = {};

    _collectPieceTaskEntries(byKey, predefinedItems);
    _collectPieceTaskEntries(byKey, currentDayTasks.toList().reversed);

    final sortedDates = attendanceMap.keys.toList()
      ..sort((a, b) => b.compareTo(a));
    for (final dateKey in sortedDates) {
      final entry = attendanceMap[dateKey];
      if (entry is Map && entry['tasks'] is Iterable) {
        _collectPieceTaskEntries(
          byKey,
          (entry['tasks'] as Iterable).toList().reversed,
        );
      }
    }

    _collectPieceTaskEntries(byKey, savedWorkerTasks);
    _collectPieceTaskEntries(byKey, savedOtherWorkerTasks);
    _collectPieceTaskEntries(byKey, otherWorkerPredefinedItems);

    return byKey.values.toList();
  }

  /// Returns an exact case-insensitive match from [catalog] if available.
  static Map<String, dynamic>? matchPieceTaskByName(
    List<Map<String, dynamic>> catalog,
    String name,
  ) {
    final needle = name.trim().toLowerCase();
    if (needle.isEmpty) return null;
    for (final entry in catalog) {
      if (entry['name'].toString().trim().toLowerCase() == needle) {
        return entry;
      }
    }
    return null;
  }

  /// Filters [catalog] by [query], prioritizing prefix matches over substrings.
  static List<Map<String, dynamic>> filterPieceTaskCatalog(
    List<Map<String, dynamic>> catalog,
    String query,
  ) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final prefix = <Map<String, dynamic>>[];
    final contains = <Map<String, dynamic>>[];
    for (final entry in catalog) {
      final lower = entry['name'].toString().trim().toLowerCase();
      if (lower.startsWith(q)) {
        prefix.add(entry);
      } else if (lower.contains(q)) {
        contains.add(entry);
      }
    }
    return [...prefix, ...contains];
  }

  /// Determines whether a piece-work [task] belongs to the given [job].
  ///
  /// Prevents cross-job collisions by checking:
  /// 1. Direct [job_id] match if present in the task and job.
  /// 2. Key matching against [bill_no] and [id].
  /// 3. Calendar date sanity check: a piece-work task performed on [taskDate]
  ///    cannot predate the job's creation date.
  /// 4. Client name check: if the task recorded a specific client name,
  ///    it must be compatible with the job's client name.
  static bool taskMatchesJob(
    Map<String, dynamic> task,
    Map<String, dynamic> job, {
    String? taskDate,
  }) {
    // 1. Direct Job ID match if task has job_id
    final taskJobId = (task['job_id'] as num?)?.toInt();
    final jobId = (job['id'] as num?)?.toInt();
    if (taskJobId != null && jobId != null) {
      return taskJobId == jobId;
    }

    // 2. Bill number / key match
    final pageNo = (task['page_no'] ?? '').toString().trim();
    if (pageNo.isEmpty) return false;
    final billNo = (job['bill_no'] ?? '').toString().trim();
    final idStr = jobId != null
        ? jobId.toString()
        : (job['id'] ?? '').toString().trim();

    final matchesKey = (billNo.isNotEmpty &&
            pageNo.toLowerCase() == billNo.toLowerCase()) ||
        (idStr.isNotEmpty && pageNo == idStr);
    if (!matchesKey) return false;

    // 3. Date sanity check: attendance date cannot predate job creation date
    if (taskDate != null && taskDate.trim().isNotEmpty) {
      final cleanTaskDate = taskDate.trim();
      final createdAtRaw = job['created_at']?.toString().trim() ?? '';
      if (createdAtRaw.isNotEmpty) {
        final jobDateStr = createdAtRaw.length >= 10
            ? createdAtRaw.substring(0, 10)
            : '';
        if (jobDateStr.isNotEmpty && cleanTaskDate.compareTo(jobDateStr) < 0) {
          // Task was logged on a calendar date BEFORE the job was created.
          return false;
        }
      }
    }

    // 4. Client name sanity check (if task recorded client_name)
    final taskClient =
        (task['client_name'] ?? '').toString().trim().toLowerCase();
    final jobClient =
        (job['client_name'] ?? '').toString().trim().toLowerCase();
    if (taskClient.isNotEmpty && jobClient.isNotEmpty) {
      final clientMatch = taskClient.contains(jobClient) ||
          jobClient.contains(taskClient) ||
          taskClient.startsWith(jobClient.split(' ').first);
      if (!clientMatch) return false;
    }

    return true;
  }

  /// Normalizes a piece-work task display name cleanly.
  static String normalizePieceTaskName(dynamic raw) {
    final trimmed = (raw ?? '').toString().trim();
    return trimmed.isEmpty ? 'Other' : trimmed;
  }

  static void _addTaskQtyByName(
    Map<String, double> totalsByKey,
    Map<String, String> namesByKey,
    Map<String, dynamic> task,
  ) {
    final qty = (task['qty'] as num?)?.toDouble() ?? 0.0;
    if (qty <= 0) return;
    final displayName = normalizePieceTaskName(task['name']);
    final key = displayName.toLowerCase();
    namesByKey.putIfAbsent(key, () => displayName);
    totalsByKey[key] = (totalsByKey[key] ?? 0.0) + qty;
  }

  /// Accumulates per-task-name piece quantities matching [billNo]/[job] in a single task list.
  static void accumulateTasksPiecesByName(
    Iterable<dynamic> tasks,
    String billNo,
    Map<String, double> totalsByKey,
    Map<String, String> namesByKey, {
    Map<String, dynamic>? job,
    String? taskDate,
  }) {
    final cleanBill = billNo.trim();
    if (cleanBill.isEmpty && job == null) return;
    final targetJob = job ?? {'bill_no': cleanBill};
    for (final task in tasks) {
      if (task is Map) {
        final mapTask = Map<String, dynamic>.from(task);
        if (taskMatchesJob(mapTask, targetJob, taskDate: taskDate)) {
          _addTaskQtyByName(totalsByKey, namesByKey, mapTask);
        }
      }
    }
  }

  /// Accumulates per-task-name piece quantities matching [billNo]/[job] across an attendance map.
  static void accumulateAttendanceMapPiecesByName(
    Map<String, dynamic> attendanceMap,
    String billNo,
    Map<String, double> totalsByKey,
    Map<String, String> namesByKey, {
    Map<String, dynamic>? job,
    String? excludeDateKey,
  }) {
    attendanceMap.forEach((dateKey, entry) {
      if (excludeDateKey != null && dateKey == excludeDateKey) return;
      if (entry is Map && entry['tasks'] is Iterable) {
        accumulateTasksPiecesByName(
          entry['tasks'] as Iterable,
          billNo,
          totalsByKey,
          namesByKey,
          job: job,
          taskDate: dateKey,
        );
      }
    });
  }

  /// Converts per-task Maps into an ordered list of `{key, name, qty}` entries.
  static List<Map<String, dynamic>> buildPieceTaskBreakdownList(
    Map<String, double> totalsByKey,
    Map<String, String> namesByKey,
  ) {
    return totalsByKey.entries
        .map(
          (e) => <String, dynamic>{
            'key': e.key,
            'name': namesByKey[e.key] ?? e.key,
            'qty': e.value,
          },
        )
        .toList();
  }

  static bool _matchesTaskNameFilter(
    Map<String, dynamic> task,
    String? taskName,
  ) {
    final filter = taskName?.trim().toLowerCase() ?? '';
    if (filter.isEmpty) return true;
    return normalizePieceTaskName(task['name']).toLowerCase() == filter;
  }

  /// Sums piece quantities matching [billNo] (and optional [taskName]) inside a single task list.
  static double sumTasksPiecesForBill(
    Iterable<dynamic> tasks,
    String billNo, {
    Map<String, dynamic>? job,
    String? taskDate,
    String? taskName,
  }) {
    final cleanBill = billNo.trim();
    if (cleanBill.isEmpty && job == null) return 0.0;
    double total = 0.0;
    final targetJob = job ?? {'bill_no': cleanBill};
    for (final task in tasks) {
      if (task is Map) {
        final mapTask = Map<String, dynamic>.from(task);
        if (taskMatchesJob(mapTask, targetJob, taskDate: taskDate) &&
            _matchesTaskNameFilter(mapTask, taskName)) {
          total += (mapTask['qty'] as num?)?.toDouble() ?? 0.0;
        }
      }
    }
    return total;
  }

  /// Sums piece quantities matching [billNo] (and optional [taskName]) across an attendance map.
  static double sumAttendanceMapPiecesForBill(
    Map<String, dynamic> attendanceMap,
    String billNo, {
    Map<String, dynamic>? job,
    String? excludeDateKey,
    String? taskName,
  }) {
    double total = 0.0;
    attendanceMap.forEach((dateKey, entry) {
      if (excludeDateKey != null && dateKey == excludeDateKey) return;
      if (entry is Map && entry['tasks'] is Iterable) {
        total += sumTasksPiecesForBill(
          entry['tasks'] as Iterable,
          billNo,
          job: job,
          taskDate: dateKey,
          taskName: taskName,
        );
      }
    });
    return total;
  }

  Future<Map<String, double>> getPieceWorkTotalsByBill({
    int? excludeWorkerId,
  }) async {
    final db = await instance.database;
    final whereParts = <String>[
      "tasks != '[]'",
      "tasks IS NOT NULL",
      if (excludeWorkerId != null) "worker_id != ?",
    ];
    final rows = await db.query(
      'worker_attendance',
      columns: ['tasks'],
      where: whereParts.join(' AND '),
      whereArgs: excludeWorkerId != null ? [excludeWorkerId] : null,
    );

    final Map<String, double> totals = {};
    for (final row in rows) {
      try {
        final decoded = jsonDecode(row['tasks'] as String);
        if (decoded is! List) continue;
        for (final task in decoded) {
          if (task is! Map) continue;
          final pageNo = (task['page_no'] ?? '').toString().trim();
          if (pageNo.isEmpty) continue;
          final qty = (task['qty'] as num?)?.toDouble() ?? 0.0;
          if (qty <= 0) continue;
          totals[pageNo] = (totals[pageNo] ?? 0.0) + qty;
        }
      } catch (e) {
        debugPrint('Error aggregating piece work totals: $e');
      }
    }
    return totals;
  }

  /// Returns a per-task-name breakdown of logged piece quantities for [billNo]/[job].
  Future<List<Map<String, dynamic>>> getPieceDoneBreakdownForJob(
    String billNo, {
    Map<String, dynamic>? job,
    int? excludeWorkerId,
  }) async {
    final cleanBill = billNo.trim();
    if (cleanBill.isEmpty && job == null) return [];
    final db = await instance.database;
    final whereParts = <String>[
      "tasks != '[]'",
      "tasks IS NOT NULL",
      if (excludeWorkerId != null) "worker_id != ?",
    ];
    final attRows = await db.query(
      'worker_attendance',
      columns: ['date', 'tasks'],
      where: whereParts.join(' AND '),
      whereArgs: excludeWorkerId != null ? [excludeWorkerId] : null,
    );

    final totalsByKey = <String, double>{};
    final namesByKey = <String, String>{};
    for (final attRow in attRows) {
      final taskDate = attRow['date']?.toString();
      try {
        final decoded = jsonDecode(attRow['tasks'] as String);
        if (decoded is! List) continue;
        accumulateTasksPiecesByName(
          decoded,
          cleanBill,
          totalsByKey,
          namesByKey,
          job: job,
          taskDate: taskDate,
        );
      } catch (_) {}
    }
    return buildPieceTaskBreakdownList(totalsByKey, namesByKey);
  }

  Future<double> getPieceDoneForJob(
    String billNo, {
    Map<String, dynamic>? job,
    int? excludeWorkerId,
    String? taskName,
  }) async {
    final breakdown = await getPieceDoneBreakdownForJob(
      billNo,
      job: job,
      excludeWorkerId: excludeWorkerId,
    );
    final filter = taskName?.trim().toLowerCase() ?? '';
    double total = 0.0;
    for (final entry in breakdown) {
      if (filter.isEmpty || entry['key'] == filter) {
        total += (entry['qty'] as num?)?.toDouble() ?? 0.0;
      }
    }
    return total;
  }

  /// Loads known piece-work tasks and their latest piece rates across workers,
  /// prioritizing the active worker's presets and recent entries.
  Future<List<Map<String, dynamic>>> getPieceTaskCatalog({
    int? workerId,
    Iterable<dynamic> predefinedItems = const [],
    Iterable<dynamic> currentDayTasks = const [],
    Map<String, dynamic> attendanceMap = const {},
  }) async {
    final db = await instance.database;
    final attRows = await db.query(
      'worker_attendance',
      columns: ['worker_id', 'tasks'],
      where: "tasks IS NOT NULL AND tasks != '[]'",
      orderBy: 'date DESC',
    );

    final workerTasks = <Map<String, dynamic>>[];
    final otherTasks = <Map<String, dynamic>>[];
    for (final row in attRows) {
      try {
        final decoded = jsonDecode(row['tasks'] as String);
        if (decoded is! List) continue;
        final target =
            (workerId != null && row['worker_id'] == workerId)
                ? workerTasks
                : otherTasks;
        for (final item in decoded.reversed) {
          if (item is Map) target.add(Map<String, dynamic>.from(item));
        }
      } catch (e) {
        debugPrint('Error decoding piece task catalog entry: $e');
      }
    }

    final workerRows = await db.query(
      'workers',
      columns: ['id', 'piece_items'],
      where: "piece_items IS NOT NULL AND piece_items != '[]'",
    );
    final otherPresets = <Map<String, dynamic>>[];
    for (final row in workerRows) {
      if (workerId != null && row['id'] == workerId) continue;
      try {
        final decoded = jsonDecode(row['piece_items'] as String);
        if (decoded is! List) continue;
        for (final item in decoded) {
          if (item is Map) otherPresets.add(Map<String, dynamic>.from(item));
        }
      } catch (e) {
        debugPrint('Error decoding worker piece items: $e');
      }
    }

    return buildPieceTaskCatalog(
      predefinedItems: predefinedItems,
      currentDayTasks: currentDayTasks,
      attendanceMap: attendanceMap,
      savedWorkerTasks: workerTasks,
      savedOtherWorkerTasks: otherTasks,
      otherWorkerPredefinedItems: otherPresets,
    );
  }

  Future<List<Map<String, dynamic>>> _attachPieceDoneSums(
    List<Map<String, Object?>> rows,
  ) async {
    if (rows.isEmpty) return [];
    final db = await instance.database;
    final attRows = await db.query(
      'worker_attendance',
      columns: ['date', 'tasks'],
      where: "tasks != '[]' AND tasks IS NOT NULL",
    );

    // Pre-decode and index all piece tasks once in O(tasks) instead of
    // re-parsing JSON inside the per-job loop O(jobs * attRows).
    final Map<int, List<({Map<String, dynamic> task, String? date})>> byJobId =
        {};
    final Map<String, List<({Map<String, dynamic> task, String? date})>>
        byBillKey = {};

    for (final attRow in attRows) {
      final taskDate = attRow['date']?.toString();
      try {
        final decoded = jsonDecode(attRow['tasks'] as String);
        if (decoded is! List) continue;
        for (final rawTask in decoded) {
          if (rawTask is! Map) continue;
          final mapTask = Map<String, dynamic>.from(rawTask);
          final qty = (mapTask['qty'] as num?)?.toDouble() ?? 0.0;
          if (qty <= 0) continue;

          final tJobId = (mapTask['job_id'] as num?)?.toInt();
          if (tJobId != null) {
            byJobId
                .putIfAbsent(tJobId, () => [])
                .add((task: mapTask, date: taskDate));
          } else {
            final pageKey =
                (mapTask['page_no'] ?? '').toString().trim().toLowerCase();
            if (pageKey.isNotEmpty) {
              byBillKey
                  .putIfAbsent(pageKey, () => [])
                  .add((task: mapTask, date: taskDate));
            }
          }
        }
      } catch (_) {}
    }

    return rows.map((row) {
      final mutable = Map<String, dynamic>.from(row);
      double total = 0.0;
      final taskTotalsByKey = <String, double>{};
      final taskNamesByKey = <String, String>{};

      void recordTask(Map<String, dynamic> task) {
        total += (task['qty'] as num).toDouble();
        _addTaskQtyByName(taskTotalsByKey, taskNamesByKey, task);
      }

      final jobId = (mutable['id'] as num?)?.toInt();
      if (jobId != null) {
        final idMatches = byJobId[jobId];
        if (idMatches != null) {
          for (final entry in idMatches) {
            recordTask(entry.task);
          }
        }
      }

      final billKey =
          (mutable['bill_no'] ?? '').toString().trim().toLowerCase();
      final idKey = jobId != null
          ? jobId.toString()
          : (mutable['id'] ?? '').toString().trim().toLowerCase();

      if (billKey.isNotEmpty) {
        final candidates = byBillKey[billKey];
        if (candidates != null) {
          for (final entry in candidates) {
            if (taskMatchesJob(entry.task, mutable, taskDate: entry.date)) {
              recordTask(entry.task);
            }
          }
        }
      }
      if (idKey.isNotEmpty && idKey != billKey) {
        final idCandidates = byBillKey[idKey];
        if (idCandidates != null) {
          for (final entry in idCandidates) {
            if (taskMatchesJob(entry.task, mutable, taskDate: entry.date)) {
              recordTask(entry.task);
            }
          }
        }
      }

      mutable['piece_done_sum'] = total;
      mutable['piece_done_by_task'] = buildPieceTaskBreakdownList(
        taskTotalsByKey,
        taskNamesByKey,
      );
      return mutable;
    }).toList();
  }

  Future<List<Map<String, dynamic>>> getActiveJobs() async {
    final db = await instance.database;
    final rows = await db.rawQuery(
      "SELECT j.*, COALESCE(SUM(d.qty_delivered), 0) as delivered_sum, (SELECT COALESCE(SUM(amount), 0) FROM payments WHERE job_id = j.id) as paid_sum FROM jobs j LEFT JOIN deliveries d ON j.id = d.job_id GROUP BY j.id ORDER BY j.created_at ASC",
    );
    return _attachPieceDoneSums(rows);
  }

  Future<List<Map<String, dynamic>>> getHistoryJobs(String query) async {
    final db = await instance.database;
    String sql =
        "SELECT j.*, (SELECT COALESCE(SUM(amount), 0) FROM payments WHERE job_id = j.id) as paid_sum FROM jobs j WHERE j.status = 'Done'";
    List<Object?> args = [];
    if (query.isNotEmpty) {
      sql +=
          " AND (j.bill_no LIKE ? OR j.client_name LIKE ?)";
      args.addAll(['%$query%', '%$query%']);
    }
    sql += " ORDER BY j.completed_at DESC";
    final rows = await db.rawQuery(sql, args);
    return _attachPieceDoneSums(rows);
  }

  Future<List<Map<String, dynamic>>> getClientHistory(String query) async {
    final db = await instance.database;
    if (query.isEmpty) return [];
    final rows = await db.rawQuery(
      "SELECT j.*, (SELECT COALESCE(SUM(amount), 0) FROM payments WHERE job_id = j.id) as paid_sum FROM jobs j WHERE j.client_name LIKE ? OR j.client_phone LIKE ? ORDER BY j.created_at DESC",
      ['$query%', '$query%'],
    );
    return _attachPieceDoneSums(rows);
  }

  Future<List<Map<String, dynamic>>> getClientUnpaidBills(
    String clientName, 
    int excludeJobId,
  ) async {
    final db = await instance.database;
    return await db.rawQuery('''
      SELECT j.*, 
             (SELECT COALESCE(SUM(amount), 0) FROM payments WHERE job_id = j.id) as paid_sum
      FROM jobs j
      WHERE j.client_name = ? 
        AND j.id != ?
        AND j.total_cost > 0
      ORDER BY j.created_at DESC
    ''', [clientName, excludeJobId]);
  }

  Future<List<Map<String, dynamic>>> getTopDebtors() async {
    final db = await instance.database;
    // Modified to subtract discount and scrap from total_cost before checking if they are a debtor.
    final result = await db.rawQuery(
      "SELECT j.client_name, j.client_phone, COUNT(j.id) as job_count, SUM(j.total_cost - COALESCE(j.discount, 0) - COALESCE(j.scrap_value, 0)) as total_bill, SUM((SELECT COALESCE(SUM(amount), 0) FROM payments WHERE job_id = j.id) + COALESCE(j.advance_paid, 0)) as total_paid FROM jobs j GROUP BY j.client_name, j.client_phone ORDER BY (total_bill - total_paid) DESC LIMIT 50",
    );
    return result
        .where(
          (row) =>
              ((row['total_bill'] as num?)?.toDouble() ?? 0) -
                  ((row['total_paid'] as num?)?.toDouble() ?? 0) >
              1.0,
        )
        .toList();
  }

  Future<void> addPayment(
    int jobId,
    double amount,
    String note, {
    String? date,
  }) async {
    final db = await instance.database;
    final paymentDate = date ?? DateTime.now().toIso8601String();

    await db.insert('payments', {
      'job_id': jobId,
      'amount': amount,
      'notes': note,
      'payment_date': paymentDate,
    });
  }

  Future<List<Map<String, dynamic>>> getJobPayments(int jobId) async {
    final db = await instance.database;
    return await db.query('payments', where: 'job_id = ?', whereArgs: [jobId]);
  }

  Future<int> importFromExcel(List<int> bytes) async {
    final db = await instance.database;
    var excel = Excel.decodeBytes(bytes);
    int importedCount = 0;
    for (var table in excel.tables.keys) {
      var rows = excel.tables[table]!.rows;
      if (rows.isEmpty) continue;
      Map<String, int> headerMap = {};
      var headerRow = rows.first;
      for (int i = 0; i < headerRow.length; i++) {
        final String val = headerRow[i]?.value.toString().toLowerCase().trim() ?? "";
        if (val.isEmpty) continue;

        if ((val.contains("date") || val.contains("booking") || val.contains("entry")) && 
            !val.contains("delivered") && !val.contains("completed") && !val.contains("finish")) {
          headerMap['created_at'] = i;
        } else if (val.contains("bill") || val.contains("invoice") || val.contains("p no") || val == "bill_no" || val == "billno") {
          headerMap['bill_no'] = i;
        } else if (val.contains("client") || val.contains("customer") || val == "name" || val.contains("client_name") || val.contains("customer_name")) {
          headerMap['client_name'] = i;
        } else if (val.contains("place") || val.contains("location") || val.contains("address") || val.contains("city") || val.contains("area")) {
          headerMap['client_place'] = i;
        } else if (val.contains("phone") || val.contains("mobile") || val.contains("contact") || val.contains("tel") || val.contains("telephone")) {
          headerMap['client_phone'] = i;
        } else if (val.contains("material") || val.contains("item") || val.contains("input") || val.contains("incoming")) {
          headerMap['material_brought'] = i;
        } else if (val.contains("qty") || val.contains("quantity") || val.contains("pcs") || val.contains("pieces") || 
            (val.contains("total") && !val.contains("cost") && !val.contains("bill") && !val.contains("days"))) {
          headerMap['qty_given'] = i;
        } else if (val.contains("product") || val.contains("output") || val.contains("workdetails") || val.contains("work details") || 
            val.contains("description") || val.contains("job details")) {
          headerMap['product_type'] = i;
        } else if (val.contains("status") || val == "state") {
          headerMap['status'] = i;
        } else if (val.contains("delivered") || val.contains("delivery") || val.contains("completed_at") || val.contains("finish date") || val.contains("completed date")) {
          headerMap['completed_at'] = i;
        } else if (val.contains("cost") || val.contains("amount") || val.contains("price") || val.contains("rate") || val == "total") {
          headerMap['total_cost'] = i;
        } else if (val.contains("advance") || val.contains("paid")) {
          headerMap['advance_paid'] = i;
        }
      }
      for (int i = 1; i < rows.length; i++) {
        var row = rows[i];
        if (row.isEmpty) continue;
        dynamic getVal(String key) =>
            headerMap.containsKey(key) && headerMap[key]! < row.length
            ? row[headerMap[key]!]?.value
            : null;

        String parseDate(dynamic rawDate) {
          if (rawDate == null) return DateTime.now().toIso8601String();
          try {
            if (rawDate is DateTime) return rawDate.toIso8601String();
            if (rawDate is int)
              return DateTime(
                1900,
                1,
                1,
              ).add(Duration(days: rawDate - 2)).toIso8601String();
            String s = rawDate.toString().replaceAll('/', '-');
            List<String> parts = s.split('-');
            if (parts.length == 3 && int.parse(parts[0]) <= 31)
              return DateTime(
                int.parse(parts[2]),
                int.parse(parts[1]),
                int.parse(parts[0]),
              ).toIso8601String();
            return DateTime.parse(s).toIso8601String();
          } catch (e) {
            return DateTime.now().toIso8601String();
          }
        }

        String clientName = getVal('client_name')?.toString() ?? "";
        if (clientName.isEmpty) continue;

        String materialName = getVal('material_brought')?.toString() ?? "";
        int qtyGiven =
            int.tryParse(getVal('qty_given')?.toString() ?? "0") ?? 0;
        String productName = getVal('product_type')?.toString() ?? "";

        // Default product qty to qtyGiven so it makes sense in the job order details
        String itemsJson = jsonEncode({
          "in": materialName.isNotEmpty
              ? [
                  {
                    "id": "mat_${DateTime.now().microsecondsSinceEpoch}",
                    "name": materialName,
                    "qty": qtyGiven,
                  },
                ]
              : [],
          "out": productName.isNotEmpty
              ? [
                  {
                    "id": "prod_${DateTime.now().microsecondsSinceEpoch}",
                    "name": productName,
                    "qty": qtyGiven,
                    "linked_ids": [],
                  },
                ]
              : [],
        });

        String rawStatus = getVal('status')?.toString().toLowerCase() ?? "";
        String finalStatus = "Ongoing";
        String? completedAt;
        var rawCompleted = getVal('completed_at');
        if (rawCompleted != null ||
            rawStatus.contains('done') ||
            rawStatus.contains('paid')) {
          finalStatus = "Done";
          completedAt = parseDate(rawCompleted ?? getVal('created_at'));
        }

        double totalCost = 0.0;
        if (headerMap.containsKey('total_cost')) {
          final val = getVal('total_cost')?.toString() ?? "0";
          final cleaned = val.replaceAll(RegExp(r'[^\d.]'), '');
          totalCost = double.tryParse(cleaned) ?? 0.0;
        }

        double advancePaid = 0.0;
        if (headerMap.containsKey('advance_paid')) {
          final val = getVal('advance_paid')?.toString() ?? "0";
          final cleaned = val.replaceAll(RegExp(r'[^\d.]'), '');
          advancePaid = double.tryParse(cleaned) ?? 0.0;
        }

        final int jobId = await db.insert('jobs', {
          'created_at': parseDate(getVal('created_at')),
          'bill_no': getVal('bill_no')?.toString() ?? "",
          'client_name': clientName,
          'client_place': getVal('client_place')?.toString() ?? "",
          'client_phone': getVal('client_phone')?.toString() ?? "",
          'material_brought': materialName,
          'qty_given': qtyGiven,
          'product_type': productName,
          'target_qty': qtyGiven, // Use qtyGiven as target output qty by default
          'items': itemsJson,
          'work_details': "",
          'total_cost': totalCost,
          'discount': 0.0,
          'scrap_value': 0.0,
          'advance_paid': advancePaid,
          'status': finalStatus,
          'completed_at': completedAt,
        });

        if (advancePaid > 0) {
          await db.insert('payments', {
            'job_id': jobId,
            'amount': advancePaid,
            'notes': 'Advance (Imported)',
            'payment_date': parseDate(getVal('created_at')),
          });
        }
        importedCount++;
      }
    }
    return importedCount;
  }

  Future<List<String>> getAllItemNames() async {
    final db = await instance.database;
    final result = await db.query('jobs', columns: ['items']);
    final Set<String> names = {};
    for (var row in result) {
      if (row['items'] == null) continue;
      try {
        final data = jsonDecode(row['items'] as String);
        for (var list in [data['in'], data['out']]) {
          if (list is List) {
            for (var i in list) {
              if (i['name']?.toString().isNotEmpty == true)
                names.add(i['name'].toString());
            }
          }
        }
      } catch (e) {}
    }
    final list = names.toList();
    list.sort();
    return list;
  }

  static const Set<String> _clientSearchColumns = {
    'client_name',
    'client_phone',
    'client_place',
  };

  /// Normalizes persisted phone values (e.g. strips trailing `.0` from numeric imports).
  static String cleanClientPhone(dynamic raw) {
    if (raw == null) return '';
    final s = raw.toString().trim();
    return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
  }

  Future<List<Map<String, Object?>>> _searchClientsByColumn(
    String column,
    String q, {
    bool matchContains = true,
  }) async {
    assert(_clientSearchColumns.contains(column));
    if (!_clientSearchColumns.contains(column)) return [];
    final clean = q.trim();
    if (clean.isEmpty) return [];
    final db = await instance.database;
    final pattern = matchContains ? '%$clean%' : '$clean%';
    return await db.rawQuery(
      '''
      SELECT client_name, client_phone, client_place
      FROM jobs
      WHERE $column IS NOT NULL
        AND TRIM($column) != ''
        AND $column LIKE ?
      GROUP BY client_name, client_phone, client_place
      ORDER BY CASE WHEN $column LIKE ? THEN 0 ELSE 1 END, MAX(id) DESC
      LIMIT 8
      ''',
      [pattern, '$clean%'],
    );
  }

  Future<List<Map<String, Object?>>> searchClients(String q) =>
      _searchClientsByColumn('client_name', q, matchContains: false);

  Future<List<Map<String, Object?>>> searchClientsByPhone(String q) =>
      _searchClientsByColumn('client_phone', q, matchContains: true);

  Future<List<Map<String, Object?>>> searchClientsByPlace(String q) =>
      _searchClientsByColumn('client_place', q, matchContains: true);

  // --- SAFE EDIT FUNCTIONS ---
  Future<int> updatePaymentRecord(
    int paymentId,
    double newAmount,
    String newDate,
  ) async {
    final db = await instance.database;
    return await db.update(
      'payments',
      {'amount': newAmount, 'payment_date': newDate},
      where: 'id = ?',
      whereArgs: [paymentId],
    );
  }

  Future<int> updateBillDetails(
    int jobId,
    String orderDate,
    String? deliveryDate,
    String workDetails,
  ) async {
    final db = await instance.database;
    return await db.update(
      'jobs',
      {
        'created_at': orderDate,
        'completed_at': deliveryDate,
        'work_details': workDetails,
      },
      where: 'id = ?',
      whereArgs: [jobId],
    );
  }

  Future<int> updateJobScrap(int jobId, double scrapValue) async {
    final db = await instance.database;
    return await db.update(
      'jobs',
      {'scrap_value': scrapValue},
      where: 'id = ?',
      whereArgs: [jobId],
    );
  }

  Future<int> updateJobAdvance(int jobId, double advancePaid) async {
    final db = await instance.database;
    return await db.update(
      'jobs',
      {'advance_paid': advancePaid},
      where: 'id = ?',
      whereArgs: [jobId],
    );
  }

  Future<String> getPublicDataPath() async {
    final dir = await getApplicationDocumentsDirectory();
    return join(dir.path, 'FabManager');
  }

  Future<Map<String, dynamic>?> getJobByBillNo(String billNo) async {
    final cleanBill = billNo.trim();
    if (cleanBill.isEmpty) return null;
    final db = await instance.database;
    final result = await db.query(
      'jobs',
      where: 'TRIM(bill_no) = ?',
      whereArgs: [cleanBill],
      orderBy: "CASE WHEN status = 'Done' THEN 1 ELSE 0 END, id DESC",
      limit: 1,
    );
    if (result.isNotEmpty) return result.first;

    final parsedId = int.tryParse(cleanBill);
    if (parsedId != null) {
      final idResult = await db.query(
        'jobs',
        where: "id = ? AND (bill_no IS NULL OR TRIM(bill_no) = '')",
        whereArgs: [parsedId],
        orderBy: "CASE WHEN status = 'Done' THEN 1 ELSE 0 END, id DESC",
        limit: 1,
      );
      if (idResult.isNotEmpty) return idResult.first;
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> getWorkersForJob(
    String billNo, {
    Map<String, dynamic>? job,
  }) async {
    final db = await instance.database;
    final query = '''
      SELECT w.name as worker_name, a.date, a.tasks
      FROM worker_attendance a
      JOIN workers w ON a.worker_id = w.id
      WHERE a.tasks != '[]' AND a.tasks IS NOT NULL
    ''';
    final results = await db.rawQuery(query);

    List<Map<String, dynamic>> linkedWork = [];
    final targetJob = job ?? {'bill_no': billNo.trim()};

    for (var row in results) {
      try {
        final tasks = jsonDecode(row['tasks'] as String) as List;
        final taskDate = row['date'] as String?;
        for (var task in tasks) {
          if (task is! Map) continue;
          final mapTask = Map<String, dynamic>.from(task);
          if (taskMatchesJob(mapTask, targetJob, taskDate: taskDate)) {
            linkedWork.add({
              'worker_name': row['worker_name'],
              'date': row['date'],
              'task_name': task['name'],
              'qty': task['qty'],
              'rate': task['rate'],
              'total': task['total'],
            });
          }
        }
      } catch (e) {
        debugPrint('Error parsing task JSON: $e');
      }
    }

    linkedWork.sort((a, b) => b['date'].compareTo(a['date']));
    return linkedWork;
  }

  /// Verifies SQLite database file integrity using PRAGMA integrity_check.
  Future<Map<String, dynamic>> checkIntegrity() async {
    try {
      final db = await database;
      final result = await db.rawQuery('PRAGMA integrity_check');
      bool isOk = false;
      String message = 'Unknown check result';
      if (result.isNotEmpty) {
        final val = result.first.values.first.toString().toLowerCase();
        isOk = (val == 'ok');
        message = result.first.values.first.toString();
      }
      return {
        'ok': isOk,
        'message': message,
      };
    } catch (e) {
      return {
        'ok': false,
        'message': e.toString(),
      };
    }
  }

  /// Verifies database schema version and required table existence.
  Future<Map<String, dynamic>> verifySchemaAndTables() async {
    try {
      final db = await database;
      final versionResult = await db.rawQuery('PRAGMA user_version');
      final version = versionResult.isNotEmpty
          ? (versionResult.first.values.first as int? ?? 0)
          : 0;

      final tablesResult = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      );
      final tableNames =
          tablesResult.map((r) => r['name']?.toString() ?? '').toSet();

      const requiredTables = [
        'jobs',
        'deliveries',
        'payments',
        'drafts',
        'workers',
        'worker_attendance',
        'worker_payments',
        'worker_payment_history',
      ];

      final missing =
          requiredTables.where((t) => !tableNames.contains(t)).toList();
      return {
        'ok': missing.isEmpty,
        'version': version,
        'missingTables': missing,
        'tableCount': tableNames.length,
      };
    } catch (e) {
      return {
        'ok': false,
        'version': 0,
        'missingTables': <String>[],
        'error': e.toString(),
      };
    }
  }
}
