import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:sqflite/sqflite.dart';

final FlutterLocalNotificationsPlugin notificationsPlugin =
    FlutterLocalNotificationsPlugin();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initNotifications();
  await DatabaseHelper.instance.database;
  runApp(const InventoryApp());
}

Future<void> initNotifications() async {
  const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
  const settings = InitializationSettings(android: androidSettings);
  await notificationsPlugin.initialize(settings);

  final androidImpl = notificationsPlugin
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  await androidImpl?.requestNotificationsPermission();
}

Future<void> showExpiryAlertNotification(int id, String title, String body) async {
  const androidDetails = AndroidNotificationDetails(
    'expiry_alerts_channel',
    'تنبيهات قرب انتهاء الصلاحية',
    channelDescription: 'إشعارات للمنتجات التي بقي على انتهائها شهر أو أقل',
    importance: Importance.high,
    priority: Priority.high,
  );
  const details = NotificationDetails(android: androidDetails);
  await notificationsPlugin.show(id, title, body, details);
}

// ==================== نموذج البيانات ====================
class Product {
  final int? id;
  final String name;
  final double price;
  final int quantity;
  final DateTime manufactureDate;
  final DateTime expiryDate;

  Product({
    this.id,
    required this.name,
    required this.price,
    required this.quantity,
    required this.manufactureDate,
    required this.expiryDate,
  });

  int get daysUntilExpiry => expiryDate.difference(DateTime.now()).inDays;

  bool get isExpiringWithinMonth => daysUntilExpiry <= 30 && daysUntilExpiry >= 0;
  bool get isExpired => daysUntilExpiry < 0;

  Product copyWith({
    int? id,
    String? name,
    double? price,
    int? quantity,
    DateTime? manufactureDate,
    DateTime? expiryDate,
  }) {
    return Product(
      id: id ?? this.id,
      name: name ?? this.name,
      price: price ?? this.price,
      quantity: quantity ?? this.quantity,
      manufactureDate: manufactureDate ?? this.manufactureDate,
      expiryDate: expiryDate ?? this.expiryDate,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'price': price,
        'quantity': quantity,
        'manufactureDate': manufactureDate.toIso8601String(),
        'expiryDate': expiryDate.toIso8601String(),
      };

  factory Product.fromMap(Map<String, dynamic> map) => Product(
        id: map['id'] as int?,
        name: map['name'] as String,
        price: (map['price'] as num).toDouble(),
        quantity: map['quantity'] as int,
        manufactureDate: DateTime.parse(map['manufactureDate'] as String),
        expiryDate: DateTime.parse(map['expiryDate'] as String),
      );
}

class SaleRecord {
  final int? id;
  final String customerName;
  final int productId;
  final String productName;
  final int soldQty;
  final double unitPrice;
  final double totalPrice;
  final DateTime createdAt;

  SaleRecord({
    this.id,
    required this.customerName,
    required this.productId,
    required this.productName,
    required this.soldQty,
    required this.unitPrice,
    required this.totalPrice,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'customerName': customerName,
        'productId': productId,
        'productName': productName,
        'soldQty': soldQty,
        'unitPrice': unitPrice,
        'totalPrice': totalPrice,
        'createdAt': createdAt.toIso8601String(),
      };

  factory SaleRecord.fromMap(Map<String, dynamic> map) => SaleRecord(
        id: map['id'] as int?,
        customerName: map['customerName'] as String,
        productId: map['productId'] as int,
        productName: map['productName'] as String,
        soldQty: map['soldQty'] as int,
        unitPrice: (map['unitPrice'] as num).toDouble(),
        totalPrice: (map['totalPrice'] as num).toDouble(),
        createdAt: DateTime.parse(map['createdAt'] as String),
      );
}

// ==================== قاعدة البيانات المحلية ====================
class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;
  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('inventory_bright_v1.db');
    return _database!;
  }

  Future<Database> _initDB(String fileName) async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, fileName);
    return openDatabase(path, version: 1, onCreate: _createDB);
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE products (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        price REAL NOT NULL,
        quantity INTEGER NOT NULL,
        manufactureDate TEXT NOT NULL,
        expiryDate TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE sales (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        customerName TEXT NOT NULL,
        productId INTEGER NOT NULL,
        productName TEXT NOT NULL,
        soldQty INTEGER NOT NULL,
        unitPrice REAL NOT NULL,
        totalPrice REAL NOT NULL,
        createdAt TEXT NOT NULL
      )
    ''');
  }

  Future<int> insertProduct(Product product) async {
    final db = await instance.database;
    return db.insert('products', product.toMap());
  }

  Future<List<Product>> getAllProducts() async {
    final db = await instance.database;
    final rows = await db.query('products', orderBy: 'expiryDate ASC');
    return rows.map((e) => Product.fromMap(e)).toList();
  }

  Future<int> updateProduct(Product product) async {
    final db = await instance.database;
    return db.update(
      'products',
      product.toMap(),
      where: 'id = ?',
      whereArgs: [product.id],
    );
  }

  Future<int> deleteProduct(int id) async {
    final db = await instance.database;
    return db.delete('products', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> recordSale({
    required Product product,
    required String customerName,
    required int soldQty,
  }) async {
    final db = await instance.database;
    final newQty = product.quantity - soldQty;
    if (newQty < 0) {
      throw Exception('الكمية المطلوبة أكبر من المتوفر في المخزون');
    }

    await db.transaction((txn) async {
      await txn.update(
        'products',
        {'quantity': newQty},
        where: 'id = ?',
        whereArgs: [product.id],
      );

      final sale = SaleRecord(
        customerName: customerName.trim().isEmpty ? 'زبون نقدي' : customerName.trim(),
        productId: product.id!,
        productName: product.name,
        soldQty: soldQty,
        unitPrice: product.price,
        totalPrice: soldQty * product.price,
        createdAt: DateTime.now(),
      );

      await txn.insert('sales', sale.toMap());
    });
  }

  Future<List<SaleRecord>> getAllSales() async {
    final db = await instance.database;
    final rows = await db.query('sales', orderBy: 'id DESC');
    return rows.map((e) => SaleRecord.fromMap(e)).toList();
  }
}

// ==================== تصدير PDF و Word ====================
class DocumentExporter {
  static String _fmtDate(DateTime d) => DateFormat('yyyy/MM/dd').format(d);

  static Future<File> exportSalePdf(SaleRecord sale) async {
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (context) => pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Padding(
            padding: const pw.EdgeInsets.all(24),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Container(
                  width: double.infinity,
                  padding: const pw.EdgeInsets.all(14),
                  decoration: const pw.BoxDecoration(
                    color: PdfColors.lightBlue100,
                  ),
                  child: pw.Text(
                    'فاتورة بيع ومستند زبون',
                    style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
                  ),
                ),
                pw.SizedBox(height: 16),
                pw.Text('اسم الزبون: ${sale.customerName}', style: const pw.TextStyle(fontSize: 14)),
                pw.Text('التاريخ: ${_fmtDate(sale.createdAt)}', style: const pw.TextStyle(fontSize: 14)),
                pw.SizedBox(height: 16),
                pw.TableHelper.fromTextArray(
                  headers: ['الإجمالي', 'سعر الوحدة', 'الكمية', 'المنتج'],
                  data: [
                    [
                      sale.totalPrice.toStringAsFixed(2),
                      sale.unitPrice.toStringAsFixed(2),
                      '${sale.soldQty}',
                      sale.productName,
                    ],
                  ],
                ),
                pw.SizedBox(height: 18),
                pw.Text(
                  'الإجمالي المستحق: ${sale.totalPrice.toStringAsFixed(2)}',
                  style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'invoice_${sale.id ?? DateTime.now().millisecondsSinceEpoch}.pdf'));
    await file.writeAsBytes(await doc.save());
    return file;
  }

  static Future<File> exportSaleWord(SaleRecord sale) async {
    // توليد مستند Word متوافق (.doc) بترميز UTF-8 وتنسيق جدول واضح للطباعة
    final htmlDoc = '''
<html xmlns:o='urn:schemas-microsoft-com:office:office'
      xmlns:w='urn:schemas-microsoft-com:office:word'
      xmlns='http://www.w3.org/TR/REC-html40'>
<head>
  <meta charset="utf-8">
  <title>فاتورة زبون</title>
  <style>
    body { font-family: Arial, sans-serif; direction: rtl; text-align: right; color: #1E293B; }
    .header { background: #E0F2FE; padding: 14px; border-radius: 8px; border-right: 6px solid #0284C7; }
    h2 { margin: 0; color: #0369A1; }
    table { width: 100%; border-collapse: collapse; margin-top: 16px; }
    th, td { border: 1px solid #CBD5E1; padding: 10px; text-align: center; }
    th { background: #F0F9FF; color: #0F172A; }
    .total { margin-top: 16px; font-size: 16px; font-weight: bold; color: #0D9488; }
  </style>
</head>
<body>
  <div class="header">
    <h2>مستند فاتورة زبون</h2>
    <p><strong>اسم الزبون:</strong> ${sale.customerName}</p>
    <p><strong>التاريخ:</strong> ${_fmtDate(sale.createdAt)}</p>
  </div>
  <table>
    <thead>
      <tr>
        <th>المنتج</th>
        <th>الكمية</th>
        <th>سعر الوحدة</th>
        <th>الإجمالي</th>
      </tr>
    </thead>
    <tbody>
      <tr>
        <td>${sale.productName}</td>
        <td>${sale.soldQty}</td>
        <td>${sale.unitPrice.toStringAsFixed(2)}</td>
        <td>${sale.totalPrice.toStringAsFixed(2)}</td>
      </tr>
    </tbody>
  </table>
  <p class="total">الإجمالي النهائي: ${sale.totalPrice.toStringAsFixed(2)}</p>
</body>
</html>
''';

    final dir = await getApplicationDocumentsDirectory();
    final file = File(p.join(dir.path, 'invoice_${sale.id ?? DateTime.now().millisecondsSinceEpoch}.doc'));
    await file.writeAsString(htmlDoc);
    return file;
  }
}

// ==================== التطبيق والواجهة الزاهية ====================
class InventoryApp extends StatelessWidget {
  const InventoryApp({super.key});

  @override
  Widget build(BuildContext context) {
    final brightScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF0EA5E9), // أزرق سماوي زاهي
      primary: const Color(0xFF0284C7),
      secondary: const Color(0xFF14B8A6), // فيروزي مشرق
      tertiary: const Color(0xFFF59E0B), // ذهبي/عنبري دافئ للتنبيه
      surface: const Color(0xFFF8FCFF),
      brightness: Brightness.light,
    );

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'مخزني الذكي',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: brightScheme,
        scaffoldBackgroundColor: const Color(0xFFF4FAFF),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFFE0F2FE),
          foregroundColor: Color(0xFF0C4A6E),
          elevation: 0,
          centerTitle: true,
        ),
        cardTheme: CardTheme(
          color: Colors.white,
          elevation: 2,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
      ),
      home: const MainHomeScreen(),
    );
  }
}

class MainHomeScreen extends StatefulWidget {
  const MainHomeScreen({super.key});

  @override
  State<MainHomeScreen> createState() => _MainHomeScreenState();
}

class _MainHomeScreenState extends State<MainHomeScreen> {
  int _currentIndex = 0;
  List<Product> _products = [];
  List<SaleRecord> _sales = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refreshData(triggerAlerts: true);
  }

  Future<void> _refreshData({bool triggerAlerts = false}) async {
    setState(() => _loading = true);
    final prods = await DatabaseHelper.instance.getAllProducts();
    final sales = await DatabaseHelper.instance.getAllSales();

    if (triggerAlerts) {
      final nearExpiry = prods.where((p) => p.isExpiringWithinMonth || p.isExpired).toList();
      for (final item in nearExpiry) {
        final msg = item.isExpired
            ? 'المنتج "${item.name}" منتهي الصلاحية (${_fmtDate(item.expiryDate)})'
            : 'المنتج "${item.name}" سينتهي خلال ${item.daysUntilExpiry} يوم (${_fmtDate(item.expiryDate)})';
        await showExpiryAlertNotification(
          item.id ?? item.name.hashCode,
          'تنبيه صلاحية منتج',
          msg,
        );
      }
    }

    setState(() {
      _products = prods;
      _sales = sales;
      _loading = false;
    });
  }

  String _fmtDate(DateTime d) => DateFormat('yyyy/MM/dd').format(d);

  Future<void> _openAddProductDialog({Product? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final priceCtrl = TextEditingController(text: existing != null ? existing.price.toString() : '');
    final qtyCtrl = TextEditingController(text: existing != null ? existing.quantity.toString() : '');
    DateTime mfgDate = existing?.manufactureDate ?? DateTime.now();
    DateTime expDate = existing?.expiryDate ?? DateTime.now().add(const Duration(days: 60));

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            backgroundColor: Colors.white,
            title: Text(existing == null ? 'إضافة منتج جديد' : 'تعديل المنتج'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: const InputDecoration(labelText: 'اسم المنتج', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: priceCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'السعر', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: qtyCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'الكمية', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  ListTile(
                    tileColor: const Color(0xFFF0F9FF),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    title: Text('تاريخ الصنع: ${_fmtDate(mfgDate)}'),
                    trailing: const Icon(Icons.calendar_month, color: Color(0xFF0284C7)),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: mfgDate,
                        firstDate: DateTime(2015),
                        lastDate: DateTime(2040),
                      );
                      if (picked != null) setLocal(() => mfgDate = picked);
                    },
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    tileColor: const Color(0xFFFFFBEB),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    title: Text('تاريخ الانتهاء: ${_fmtDate(expDate)}'),
                    trailing: const Icon(Icons.event_available, color: Color(0xFFD97706)),
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: ctx,
                        initialDate: expDate,
                        firstDate: DateTime(2015),
                        lastDate: DateTime(2045),
                      );
                      if (picked != null) setLocal(() => expDate = picked);
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              FilledButton(
                onPressed: () async {
                  final name = nameCtrl.text.trim();
                  final price = double.tryParse(priceCtrl.text.trim()) ?? -1;
                  final qty = int.tryParse(qtyCtrl.text.trim()) ?? -1;
                  if (name.isEmpty || price < 0 || qty < 0) return;

                  if (existing == null) {
                    await DatabaseHelper.instance.insertProduct(
                      Product(
                        name: name,
                        price: price,
                        quantity: qty,
                        manufactureDate: mfgDate,
                        expiryDate: expDate,
                      ),
                    );
                  } else {
                    await DatabaseHelper.instance.updateProduct(
                      existing.copyWith(
                        name: name,
                        price: price,
                        quantity: qty,
                        manufactureDate: mfgDate,
                        expiryDate: expDate,
                      ),
                    );
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  await _refreshData(triggerAlerts: true);
                },
                child: const Text('حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openSellDialog(Product product) async {
    final customerCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '1');

    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          backgroundColor: Colors.white,
          title: Text('بيع / صرف: ${product.name}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('الكمية المتوفرة حاليًا: ${product.quantity}'),
              const SizedBox(height: 10),
              TextField(
                controller: customerCtrl,
                decoration: const InputDecoration(
                  labelText: 'اسم الزبون (اختياري)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: qtyCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'الكمية المباعة',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            FilledButton(
              onPressed: () async {
                final soldQty = int.tryParse(qtyCtrl.text.trim()) ?? 0;
                if (soldQty <= 0 || soldQty > product.quantity) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('أدخل كمية صحيحة لا تتجاوز المتوفر')),
                  );
                  return;
                }
                await DatabaseHelper.instance.recordSale(
                  product: product,
                  customerName: customerCtrl.text,
                  soldQty: soldQty,
                );
                if (ctx.mounted) Navigator.pop(ctx);
                await _refreshData();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('تم خصم $soldQty من "${product.name}" وتسجيل العملية')),
                  );
                }
              },
              child: const Text('تأكيد البيع'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final alertProducts = _products.where((p) => p.isExpiringWithinMonth || p.isExpired).toList();

    final screens = [
      _buildProductsTab(),
      _buildAlertsTab(alertProducts),
      _buildSalesTab(),
    ];

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _currentIndex == 0
                ? 'المنتجات والمخزون'
                : _currentIndex == 1
                    ? 'تنبيهات الصلاحية (شهر أو أقل)'
                    : 'الفواتير وتصدير المستندات',
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: () => _refreshData(triggerAlerts: true),
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : screens[_currentIndex],
        floatingActionButton: _currentIndex == 0
            ? FloatingActionButton.extended(
                backgroundColor: const Color(0xFF0284C7),
                foregroundColor: Colors.white,
                onPressed: () => _openAddProductDialog(),
                icon: const Icon(Icons.add),
                label: const Text('إضافة منتج'),
              )
            : null,
        bottomNavigationBar: NavigationBar(
          backgroundColor: Colors.white,
          indicatorColor: const Color(0xFFBAE6FD),
          selectedIndex: _currentIndex,
          onDestinationSelected: (i) => setState(() => _currentIndex = i),
          destinations: [
            const NavigationDestination(
              icon: Icon(Icons.inventory_2_outlined),
              selectedIcon: Icon(Icons.inventory_2),
              label: 'المنتجات',
            ),
            NavigationDestination(
              icon: Badge(
                isLabelVisible: alertProducts.isNotEmpty,
                label: Text('${alertProducts.length}'),
                child: const Icon(Icons.notifications_active_outlined),
              ),
              selectedIcon: const Icon(Icons.notifications_active),
              label: 'التنبيهات',
            ),
            const NavigationDestination(
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long),
              label: 'المستندات',
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProductsTab() {
    if (_products.isEmpty) {
      return const Center(child: Text('لا توجد منتجات بعد. اضغط على "إضافة منتج" للبدء.'));
    }

    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: _products.length,
      itemBuilder: (ctx, i) {
        final item = _products[i];
        final isWarn = item.isExpiringWithinMonth || item.isExpired;

        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.name,
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: item.quantity > 0 ? const Color(0xFFCCFBF1) : const Color(0xFFFEE2E2),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        'الكمية: ${item.quantity}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: item.quantity > 0 ? const Color(0xFF0F766E) : const Color(0xFFB91C1C),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text('السعر: ${item.price.toStringAsFixed(2)}'),
                Text('تاريخ الصنع: ${_fmtDate(item.manufactureDate)}  |  تاريخ الانتهاء: ${_fmtDate(item.expiryDate)}'),
                if (isWarn) ...[
                  const SizedBox(height: 6),
                  Text(
                    item.isExpired
                        ? 'تنبيه: المنتج منتهي الصلاحية!'
                        : 'تنبيه: متبقي ${item.daysUntilExpiry} يوم على انتهاء الصلاحية',
                    style: const TextStyle(color: Color(0xFFB45309), fontWeight: FontWeight.bold),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: item.quantity > 0 ? () => _openSellDialog(item) : null,
                      icon: const Icon(Icons.shopping_cart_checkout),
                      label: const Text('بيع / خصم كمية'),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.edit, color: Color(0xFF0284C7)),
                      onPressed: () => _openAddProductDialog(existing: item),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline, color: Color(0xFFEF4444)),
                      onPressed: () async {
                        if (item.id != null) {
                          await DatabaseHelper.instance.deleteProduct(item.id!);
                          await _refreshData();
                        }
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAlertsTab(List<Product> alerts) {
    if (alerts.isEmpty) {
      return const Center(child: Text('ممتاز! لا توجد منتجات شارف انتهاؤها خلال شهر.'));
    }

    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: alerts.length,
      itemBuilder: (ctx, i) {
        final item = alerts[i];
        return Card(
          color: const Color(0xFFFFFBEB),
          margin: const EdgeInsets.only(bottom: 10),
          child: ListTile(
            leading: const Icon(Icons.warning_amber_rounded, color: Color(0xFFF59E0B), size: 32),
            title: Text(item.name, style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(
              item.isExpired
                  ? 'منتهي منذ ${item.daysUntilExpiry.abs()} يوم (${_fmtDate(item.expiryDate)})'
                  : 'ينتهي خلال ${item.daysUntilExpiry} يوم (${_fmtDate(item.expiryDate)}) - الكمية: ${item.quantity}',
            ),
          ),
        );
      },
    );
  }

  Widget _buildSalesTab() {
    if (_sales.isEmpty) {
      return const Center(child: Text('لا توجد فواتير بعد. نفّذ عملية بيع من تبويب المنتجات.'));
    }

    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: _sales.length,
      itemBuilder: (ctx, i) {
        final sale = _sales[i];
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'الزبون: ${sale.customerName}  (${_fmtDate(sale.createdAt)})',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                const SizedBox(height: 4),
                Text('المنتج: ${sale.productName} × ${sale.soldQty}'),
                Text('الإجمالي: ${sale.totalPrice.toStringAsFixed(2)}'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: () async {
                        final file = await DocumentExporter.exportSalePdf(sale);
                        await Share.shareXFiles([XFile(file.path)], text: 'فاتورة ${sale.customerName}');
                      },
                      icon: const Icon(Icons.picture_as_pdf),
                      label: const Text('تصدير ومشاركة PDF'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final pdfFile = await DocumentExporter.exportSalePdf(sale);
                        await Printing.layoutPdf(onLayout: (_) async => pdfFile.readAsBytes());
                      },
                      icon: const Icon(Icons.print),
                      label: const Text('طباعة مباشرة'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        final docFile = await DocumentExporter.exportSaleWord(sale);
                        await Share.shareXFiles([XFile(docFile.path)], text: 'مستند Word - ${sale.customerName}');
                      },
                      icon: const Icon(Icons.description),
                      label: const Text('تصدير Word (.doc)'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
