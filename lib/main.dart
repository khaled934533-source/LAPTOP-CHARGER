import 'dart:async';
import 'dart:convert';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const LaptopChargerApp());

const gold = Color(0xFFD6B15E);
const bg = Color(0xFF0B1020);

class LaptopChargerApp extends StatelessWidget {
  const LaptopChargerApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'شحن اللابتوب',
    theme: ThemeData.dark().copyWith(
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme.fromSeed(seedColor: gold, brightness: Brightness.dark),
      appBarTheme: const AppBarTheme(backgroundColor: bg, foregroundColor: Colors.white),
      cardTheme: CardThemeData(color: const Color(0xFF151D30), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
    ),
    home: const DashboardPage(),
  );
}

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});
  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  final battery = Battery();
  final notifications = FlutterLocalNotificationsPlugin();
  Timer? timer;
  int level = 0;
  BatteryState state = BatteryState.unknown;
  String? error;
  String server = '';
  String token = '';
  bool monitoring = false;
  int? previousLevel;
  DateTime? lastUpdated;
  List<Map<String, dynamic>> history = [];
  int? minutesRemaining;

  @override
  void initState() {
    super.initState();
    _initNotifications();
    _load();
  }

  Future<void> _initNotifications() async {
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    await notifications.initialize(const InitializationSettings(android: android));
    const channel = AndroidNotificationChannel('battery_alerts', 'تنبيهات البطارية', description: 'تنبيهات انخفاض واكتمال شحن اللابتوب', importance: Importance.max);
    await notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(channel);
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    server = p.getString('server') ?? '';
    token = p.getString('token') ?? '';
    history = (p.getStringList('history') ?? []).map((e) => Map<String, dynamic>.from(jsonDecode(e))).toList();
    if (mounted) setState(() {});
    await refresh();
    _start();
  }

  void _start() {
    timer?.cancel();
    timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
    if (mounted) setState(() => monitoring = true);
  }

  Future<void> refresh() async {
    try {
      final pct = await battery.batteryLevel;
      final st = await battery.batteryState;
      int? remaining;
      try {
        remaining = await battery.isInBatterySaveMode ? null : null;
      } catch (_) {}
      if (!mounted) return;
      final old = previousLevel;
      setState(() {
        level = pct;
        state = st;
        error = null;
        lastUpdated = DateTime.now();
        minutesRemaining = remaining;
      });
      if (old != null && old > 10 && pct <= 10) {
        await _notify('البطارية منخفضة', 'شحن اللابتوب وصل إلى $pct٪.');
      }
      if (old != null && old < 99 && pct >= 99) {
        await _notify('اكتمل الشحن تقريباً', 'شحن اللابتوب وصل إلى $pct٪.');
      }
      previousLevel = pct;
      _addHistory(pct, st);
      await _sendToServer(pct, st);
    } catch (e) {
      if (mounted) setState(() => error = 'تعذر قراءة البطارية: $e');
    }
  }

  Future<void> _notify(String title, String body) async {
    const details = NotificationDetails(android: AndroidNotificationDetails('battery_alerts', 'تنبيهات البطارية', channelDescription: 'تنبيهات البطارية', importance: Importance.max, priority: Priority.high));
    await notifications.show(DateTime.now().millisecondsSinceEpoch ~/ 1000, title, body, details);
  }

  Future<void> _addHistory(int pct, BatteryState st) async {
    final now = DateTime.now();
    if (history.isNotEmpty) {
      final last = history.first;
      if (last['level'] == pct && last['state'] == st.name && now.difference(DateTime.parse(last['time'])).inMinutes < 5) return;
    }
    history.insert(0, {'level': pct, 'state': st.name, 'time': now.toIso8601String()});
    if (history.length > 300) history = history.take(300).toList();
    final p = await SharedPreferences.getInstance();
    await p.setStringList('history', history.map(jsonEncode).toList());
    if (mounted) setState(() {});
  }

  Future<void> _sendToServer(int pct, BatteryState st) async {
    if (server.isEmpty || token.isEmpty) return;
    try {
      await http.post(Uri.parse('${server.replaceAll(RegExp(r'/+$'), '')}/api/v1/telemetry'),
        headers: {'content-type': 'application/json', 'x-api-token': token},
        body: jsonEncode({'level': pct, 'state': st.name, 'updated_at': DateTime.now().toUtc().toIso8601String()}),
      ).timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  Future<void> _saveSettings() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('server', server);
    await p.setString('token', token);
    if (mounted) Navigator.pop(context);
    await refresh();
  }

  Future<void> _settings() async {
    final serverController = TextEditingController(text: server);
    final tokenController = TextEditingController(text: token);
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('إعداد الاتصال بالإنترنت'),
      content: SizedBox(width: 420, child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: serverController, decoration: const InputDecoration(labelText: 'رابط الخادم HTTPS', hintText: 'https://example.com')),
        TextField(controller: tokenController, decoration: const InputDecoration(labelText: 'رمز الجهاز'), obscureText: true),
        const SizedBox(height: 8),
        const Text('أدخل نفس الرابط والرمز في Windows وAndroid. لا تستخدم HTTP عبر الإنترنت.', style: TextStyle(color: Colors.orangeAccent, fontSize: 12)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(onPressed: () async {
          server = serverController.text.trim();
          token = tokenController.text.trim();
          await _saveSettings();
        }, child: const Text('حفظ')),
      ],
    ));
    serverController.dispose();
    tokenController.dispose();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final charging = state == BatteryState.charging || state == BatteryState.full;
    return Scaffold(
      appBar: AppBar(title: const Text('شحن اللابتوب', style: TextStyle(fontWeight: FontWeight.bold)), actions: [IconButton(onPressed: _settings, icon: const Icon(Icons.settings_outlined))]),
      body: RefreshIndicator(onRefresh: refresh, child: ListView(padding: const EdgeInsets.all(18), children: [
        Card(child: Padding(padding: const EdgeInsets.all(24), child: Column(children: [
          const Text('نسبة شحن البطارية', style: TextStyle(color: Colors.white70)),
          const SizedBox(height: 14),
          SizedBox(width: 190, height: 190, child: Stack(alignment: Alignment.center, children: [
            SizedBox.expand(child: CircularProgressIndicator(value: level / 100, strokeWidth: 13, backgroundColor: Colors.white10, color: level <= 10 ? Colors.redAccent : gold)),
            Text('$level%', style: const TextStyle(fontSize: 48, fontWeight: FontWeight.bold)),
          ])),
          const SizedBox(height: 16),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(charging ? Icons.bolt : Icons.battery_std, color: gold), const SizedBox(width: 8), Text(charging ? 'متصل بالشاحن' : state == BatteryState.discharging ? 'يعمل على البطارية' : 'حالة الطاقة غير معروفة')]),
          if (lastUpdated != null) Text('آخر تحديث: ${DateFormat('yyyy/MM/dd  HH:mm:ss').format(lastUpdated!)}', style: const TextStyle(color: Colors.white54, fontSize: 12)),
        ]))),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(child: _stat('تنبيه انخفاض', '10٪', Icons.battery_alert, Colors.redAccent)),
          const SizedBox(width: 10),
          Expanded(child: _stat('تنبيه الشحن', '99٪', Icons.battery_full, Colors.greenAccent)),
        ]),
        const SizedBox(height: 14),
        Card(child: ListTile(leading: Icon(monitoring ? Icons.monitor_heart : Icons.pause_circle, color: gold), title: Text(monitoring ? 'المراقبة تعمل أثناء فتح التطبيق' : 'المراقبة متوقفة'), subtitle: Text(server.isEmpty ? 'لم يتم إعداد خادم الإنترنت بعد' : 'الخادم: $server'), trailing: IconButton(onPressed: _settings, icon: const Icon(Icons.tune)))),
        if (error != null) Padding(padding: const EdgeInsets.all(8), child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
        const SizedBox(height: 16),
        const Text('سجل الشحن', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (history.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('سيظهر سجل تغيّر البطارية هنا بعد بدء المراقبة.'))),
        ...history.take(30).map((e) => Card(child: ListTile(dense: true, leading: const Icon(Icons.battery_charging_full, color: gold), title: Text('${e['level']}٪  •  ${e['state']}'), subtitle: Text(DateFormat('yyyy/MM/dd  HH:mm').format(DateTime.parse(e['time']).toLocal()))))),
        const SizedBox(height: 20),
        const Text('ملاحظة: يجب أن يعمل برنامج Windows باستمرار لإرسال قياسات اللابتوب. إشعارات Android أثناء إغلاق التطبيق تحتاج إعداد FCM في مرحلة الربط.', style: TextStyle(color: Colors.white54, fontSize: 12)),
      ])),
    );
  }

  Widget _stat(String title, String value, IconData icon, Color color) => Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [Icon(icon, color: color), const SizedBox(height: 8), Text(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: color)), Text(title, style: const TextStyle(color: Colors.white70))])));
}
