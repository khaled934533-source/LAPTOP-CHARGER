import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const LaptopChargerApp());

const gold = Color(0xFFD6B15E);
const bg = Color(0xFF0B1020);
const udpPort = 45876;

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
  RawDatagramSocket? socket;
  int level = 0;
  BatteryState state = BatteryState.unknown;
  String? error;
  bool monitoring = false;
  int? previousLevel;
  DateTime? lastUpdated;
  List<Map<String, dynamic>> history = [];
  bool get isWindows => Platform.isWindows;
  bool get isAndroid => Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    _initNotifications();
    _load();
  }

  Future<void> _initNotifications() async {
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    await notifications.initialize(const InitializationSettings(android: android));
    const channel = AndroidNotificationChannel('battery_alerts', 'تنبيهات البطارية', description: 'تنبيهات انخفاض واكتمال شحن بطارية اللابتوب', importance: Importance.max);
    await notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.createNotificationChannel(channel);
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    history = (p.getStringList('history') ?? []).map((e) => Map<String, dynamic>.from(jsonDecode(e))).toList();
    if (mounted) setState(() {});
    if (isWindows) {
      await refreshLaptopBattery();
      _startBroadcaster();
    } else if (isAndroid) {
      await _startReceiver();
    } else {
      if (mounted) setState(() => error = 'هذا الإصدار يدعم Windows وAndroid فقط.');
    }
  }

  Future<void> _startBroadcaster() async {
    timer?.cancel();
    try {
      socket?.close();
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket!.broadcastEnabled = true;
      await _broadcast();
      timer = Timer.periodic(const Duration(seconds: 3), (_) => _broadcast());
      if (mounted) setState(() { monitoring = true; error = null; });
    } catch (e) {
      if (mounted) setState(() => error = 'تعذر تشغيل بث Wi-Fi: $e');
    }
  }

  Future<void> _broadcast() async {
    try {
      final pct = await battery.batteryLevel;
      final st = await battery.batteryState;
      final payload = utf8.encode(jsonEncode({
        'type': 'laptop_charger',
        'level': pct,
        'state': st.name,
        'updated_at': DateTime.now().toIso8601String(),
      }));
      socket?.send(payload, InternetAddress('255.255.255.255'), udpPort);
      if (!mounted) return;
      setState(() {
        level = pct;
        state = st;
        lastUpdated = DateTime.now();
        error = null;
      });
      await _addHistory(pct, st);
    } catch (e) {
      if (mounted) setState(() => error = 'تعذر قراءة أو بث البطارية: $e');
    }
  }

  Future<void> _startReceiver() async {
    try {
      socket?.close();
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, udpPort, reuseAddress: true);
      socket!.listen((event) {
        if (event != RawSocketEvent.read) return;
        Datagram? datagram;
        while ((datagram = socket?.receive()) != null) {
          try {
            final data = jsonDecode(utf8.decode(datagram!.data)) as Map<String, dynamic>;
            if (data['type'] != 'laptop_charger') continue;
            final pct = (data['level'] as num).toInt();
            if (pct < 0 || pct > 100) continue;
            final st = _parseState(data['state'] as String?);
            _acceptTelemetry(pct, st);
          } catch (_) {
            // Ignore unrelated or malformed LAN packets.
          }
        }
      });
      if (mounted) setState(() { monitoring = true; error = null; });
    } catch (e) {
      if (mounted) setState(() { monitoring = false; error = 'تعذر استقبال بيانات Wi-Fi: $e'; });
    }
  }

  BatteryState _parseState(String? value) {
    for (final item in BatteryState.values) {
      if (item.name == value) return item;
    }
    return BatteryState.unknown;
  }

  Future<void> _acceptTelemetry(int pct, BatteryState st) async {
    final old = previousLevel;
    if (!mounted) return;
    setState(() {
      level = pct;
      state = st;
      lastUpdated = DateTime.now();
      error = null;
      monitoring = true;
    });
    if (old != null && old > 10 && pct <= 10) {
      await _notify('البطارية منخفضة', 'شحن اللابتوب وصل إلى $pct٪.');
    }
    if (old != null && old < 99 && pct >= 99) {
      await _notify('اكتمل الشحن تقريباً', 'شحن اللابتوب وصل إلى $pct٪.');
    }
    previousLevel = pct;
    await _addHistory(pct, st);
  }

  Future<void> refreshLaptopBattery() async {
    try {
      final pct = await battery.batteryLevel;
      final st = await battery.batteryState;
      if (!mounted) return;
      setState(() { level = pct; state = st; lastUpdated = DateTime.now(); error = null; });
      await _addHistory(pct, st);
    } catch (e) {
      if (mounted) setState(() => error = 'تعذر قراءة بطارية اللابتوب: $e');
    }
  }

  Future<void> _notify(String title, String body) async {
    const details = NotificationDetails(android: AndroidNotificationDetails('battery_alerts', 'تنبيهات البطارية', channelDescription: 'تنبيهات بطارية اللابتوب', importance: Importance.max, priority: Priority.high));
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

  Future<void> _showInfo() async {
    await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('الاتصال عبر Wi-Fi المحلي'),
      content: const Text('1. وصّل اللابتوب والجوال بنفس شبكة Wi-Fi.\n2. افتح هذا التطبيق على Windows أولاً.\n3. افتح التطبيق على Android لاستقبال نسبة الشحن.\n\nيستخدم التطبيق بث UDP محلياً على المنفذ 45876، ولا يحتاج إنترنت أو خادم أو حساباً. اسمح للتطبيق عبر جدار حماية Windows على الشبكات الخاصة. يجب إبقاء التطبيقين مفتوحين لاستمرار التحديثات والتنبيهات.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('حسناً'))],
    ));
  }

  @override
  void dispose() {
    timer?.cancel();
    socket?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final charging = state == BatteryState.charging || state == BatteryState.full;
    return Scaffold(
      appBar: AppBar(title: const Text('شحن اللابتوب', style: TextStyle(fontWeight: FontWeight.bold)), actions: [IconButton(onPressed: _showInfo, icon: const Icon(Icons.info_outline))]),
      body: RefreshIndicator(onRefresh: isWindows ? refreshLaptopBattery : _startReceiver, child: ListView(padding: const EdgeInsets.all(18), children: [
        Card(child: Padding(padding: const EdgeInsets.all(24), child: Column(children: [
          const Text('نسبة شحن بطارية اللابتوب', style: TextStyle(color: Colors.white70)),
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
        Card(child: ListTile(
          leading: Icon(monitoring ? Icons.wifi : Icons.wifi_off, color: gold),
          title: Text(isWindows ? 'اللابتوب يبث بيانات البطارية' : 'بانتظار بيانات اللابتوب'),
          subtitle: Text(isWindows ? 'إرسال محلي عبر Wi-Fi كل 3 ثوانٍ • UDP $udpPort' : 'افتح تطبيق Windows على نفس شبكة Wi-Fi • UDP $udpPort'),
          trailing: Icon(monitoring ? Icons.check_circle : Icons.sync, color: monitoring ? Colors.greenAccent : Colors.orangeAccent),
        )),
        if (error != null) Padding(padding: const EdgeInsets.all(8), child: Text(error!, style: const TextStyle(color: Colors.redAccent))),
        const SizedBox(height: 16),
        const Text('سجل الشحن', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (history.isEmpty) const Card(child: Padding(padding: EdgeInsets.all(18), child: Text('سيظهر سجل تغيّر البطارية هنا بعد بدء المراقبة.'))),
        ...history.take(30).map((e) => Card(child: ListTile(dense: true, leading: const Icon(Icons.battery_charging_full, color: gold), title: Text('${e['level']}٪  •  ${e['state']}'), subtitle: Text(DateFormat('yyyy/MM/dd  HH:mm').format(DateTime.parse(e['time']).toLocal()))))),
        const SizedBox(height: 20),
        Text(isWindows ? 'اترك تطبيق Windows مفتوحاً لإرسال القياسات. اسمح له في جدار حماية Windows على الشبكات الخاصة.' : 'اترك التطبيق مفتوحاً لاستقبال التحديثات والتنبيهات. يجب أن يكون الجهازان على شبكة Wi-Fi نفسها.', style: const TextStyle(color: Colors.white54, fontSize: 12)),
      ])),
    );
  }

  Widget _stat(String title, String value, IconData icon, Color color) => Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(children: [Icon(icon, color: color), const SizedBox(height: 8), Text(value, style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: color)), Text(title, style: const TextStyle(color: Colors.white70))])));
}
