import 'dart:convert';

import 'package:clashroot/service/control.dart';
import 'package:clashroot/service/path.dart';
import 'package:clashroot/service/yaml.dart';
import 'package:clashroot/view/control.dart';
import 'package:clashroot/view/overview.dart';
import 'package:clashroot/view/split.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

final GlobalKey<ScaffoldMessengerState> scaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();
final ValueNotifier<ThemeMode> themeModeNotifier = ValueNotifier<ThemeMode>(
  ThemeMode.system,
);

void toggleAppTheme(BuildContext context) {
  themeModeNotifier.value =
      Theme.of(context).brightness == Brightness.dark
          ? ThemeMode.light
          : ThemeMode.dark;
}

Widget themeToggleButton(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return IconButton(
    tooltip: isDark ? '切换浅色模式' : '切换深色模式',
    icon: Icon(isDark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
    onPressed: () => toggleAppTheme(context),
  );
}

class BottomNavBar extends StatefulWidget {
  const BottomNavBar({super.key});

  @override
  State<BottomNavBar> createState() => _BottomNavBarState();
}

class _BottomNavBarState extends State<BottomNavBar> {
  int _selectedIndex = 0;
  late final PageController _pageController = PageController();

  void _onItemTapped(int index) {
    setState(() => _selectedIndex = index);
    _pageController.jumpToPage(index);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: PageView(
        controller: _pageController,
        physics: const NeverScrollableScrollPhysics(),
        children: const [OverviewView(), SplitView(), ControlView()],
      ),
      bottomNavigationBar: NavigationBar(
        height: 64,
        labelPadding: const EdgeInsets.only(top: 2),
        backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        indicatorColor: Theme.of(context).colorScheme.secondaryContainer,
        indicatorShape: const StadiumBorder(),
        elevation: 0,
        shadowColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          return TextStyle(
            fontSize: 12,
            fontWeight:
                states.contains(WidgetState.selected)
                    ? FontWeight.w600
                    : FontWeight.w500,
            color:
                states.contains(WidgetState.selected)
                    ? Theme.of(context).colorScheme.onSurface
                    : Theme.of(context).colorScheme.onSurfaceVariant,
          );
        }),
        selectedIndex: _selectedIndex,
        onDestinationSelected: _onItemTapped,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined, size: 22),
            selectedIcon: Icon(Icons.home, size: 22),
            label: '概览',
          ),
          NavigationDestination(
            icon: Icon(Icons.call_split_outlined, size: 22),
            selectedIcon: Icon(Icons.call_split, size: 22),
            label: '分流',
          ),
          NavigationDestination(
            icon: Icon(Icons.power_settings_new, size: 22),
            label: '控制',
          ),
        ],
      ),
    );
  }
}

VoidCallback showSnackBarGlobal(String type, String text) {
  final messenger = scaffoldMessengerKey.currentState;
  if (messenger == null) return () {};

  final cs = Theme.of(messenger.context).colorScheme;
  messenger.clearSnackBars();

  if (type == 'load') {
    messenger.showSnackBar(
      SnackBar(
        duration: const Duration(hours: 1),
        content: Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: cs.inversePrimary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  } else {
    final isOk = type == 'success';
    messenger.showSnackBar(
      SnackBar(
        duration: Duration(seconds: isOk ? 2 : 3),
        content: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            Clipboard.setData(ClipboardData(text: text));
          },
          child: Row(
            children: [
              Icon(
                isOk ? Icons.check_circle : Icons.error,
                size: 18,
                color: isOk ? cs.inversePrimary : cs.error,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(text)),
            ],
          ),
        ),
      ),
    );
  }

  return () {
    messenger.hideCurrentSnackBar();
  };
}

/// 上传/下载分段流量条；total 为 0 时显示空轨道（代表未提供流量头）
class TrafficBar extends StatelessWidget {
  final int upload;
  final int download;
  final int total;

  const TrafficBar({
    super.key,
    required this.upload,
    required this.download,
    required this.total,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(99),
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          final usedW =
              total > 0
                  ? (w * (upload + download) / total).clamp(0.0, w).toDouble()
                  : 0.0;
          return Container(
            width: double.infinity,
            height: 6,
            color: cs.outlineVariant,
            child:
                usedW > 0
                    ? Align(
                      alignment: Alignment.centerLeft,
                      child: Container(width: usedW, color: cs.primary),
                    )
                    : const SizedBox.shrink(),
          );
        },
      ),
    );
  }
}

class ClashProcessInfo {
  final int code;
  final String pid;
  final String ppid;
  final String cpu;
  final String mem;
  final String rss;
  final String vmSize;
  final String vmHwm;
  final String state;
  final String raw;

  const ClashProcessInfo({
    required this.code,
    required this.pid,
    required this.ppid,
    required this.cpu,
    required this.mem,
    required this.rss,
    required this.vmSize,
    required this.vmHwm,
    required this.state,
    required this.raw,
  });

  bool get running => code == 0 && pid.isNotEmpty;

  static String _field(String raw, String key) {
    final m = RegExp('^$key:\\s*(.+)\$', multiLine: true).firstMatch(raw);
    return m?.group(1)?.trim() ?? '';
  }

  static String _kbToMb(String line) {
    final m = RegExp(r'(\d+)\s*kB').firstMatch(line);
    if (m == null) return line;
    return '${(int.parse(m.group(1)!) / 1024).toStringAsFixed(1)} MB';
  }

  static ClashProcessInfo parse(String raw) {
    final codeM = RegExp(r'^code=(-?\d+)', multiLine: true).firstMatch(raw);
    final psM = RegExp(
      r'^\s*(\d+)\s+(\d+)\s+([\d.]+)\s+([\d.]+)\s+\S+',
      multiLine: true,
    ).firstMatch(raw);
    final sizeKb = RegExp(
      r'(\d+)\s*kB',
    ).firstMatch(_field(raw, 'VmSize'))?.group(1);
    return ClashProcessInfo(
      code: codeM != null ? int.parse(codeM.group(1)!) : -1,
      pid: psM?.group(1) ?? _field(raw, 'Pid'),
      ppid: psM?.group(2) ?? _field(raw, 'PPid'),
      cpu: psM?.group(3) ?? '--',
      mem: psM?.group(4) ?? '--',
      rss: _field(raw, 'VmRSS').isEmpty ? '--' : _kbToMb(_field(raw, 'VmRSS')),
      vmSize:
          sizeKb == null
              ? '--'
              : '${(int.parse(sizeKb) / 1048576).toStringAsFixed(2)} GB',
      vmHwm:
          _field(raw, 'VmHWM').isEmpty ? '--' : _kbToMb(_field(raw, 'VmHWM')),
      state: _field(raw, 'State'),
      raw: raw,
    );
  }
}

Future<void> openClashWebUi() async {
  try {
    final data = await yamlRead(dataPath);
    final uri = Uri.parse('http://127.0.0.1:${data['port']}/ui');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (e) {
    showSnackBarGlobal('error', '$e');
  }
}

Future<void> exportClashLog() async {
  try {
    final log = await readLogTail(300);
    final now = DateTime.now();
    String p(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${now.year}${p(now.month)}${p(now.day)}_${p(now.hour)}${p(now.minute)}${p(now.second)}';
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(utf8.encode(log), mimeType: 'text/plain')],
        fileNameOverrides: ['clash-log-$stamp.txt'],
      ),
    );
  } catch (e) {
    showSnackBarGlobal('error', '$e');
  }
}
