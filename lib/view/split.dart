import 'package:clashroot/service/path.dart';
import 'package:clashroot/service/subscriptions.dart';
import 'package:clashroot/service/yaml.dart';
import 'package:clashroot/widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_device_apps/flutter_device_apps.dart';

class SplitView extends StatefulWidget {
  const SplitView({super.key});

  @override
  State<SplitView> createState() => _SplitViewState();
}

class _SplitViewState extends State<SplitView>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => false;

  List<AppInfo> apps = [];
  List<AppInfo> filteredApps = [];
  bool isLoading = true;
  bool onlySelected = false;
  String _query = '';

  Set<String> selectedPackages = {};
  Set<String> savedPackages = {};
  bool isWhitelist = false;

  @override
  void initState() {
    super.initState();
    _loadAppsAndYaml();
  }

  Future<void> _loadAppsAndYaml() async {
    try {
      final data = await yamlRead(dataPath);

      // 黑名单优先：有 exclude-package 就是黑名单，否则看 include-package，都没有则默认黑名单
      if (data['exclude-package'] != null) {
        isWhitelist = false;
        savedPackages = List<String>.from(data['exclude-package']).toSet();
      } else if (data['include-package'] != null) {
        isWhitelist = true;
        savedPackages = List<String>.from(data['include-package']).toSet();
      } else {
        isWhitelist = false;
        savedPackages = {};
      }
      selectedPackages = savedPackages.toSet();

      final appList = await FlutterDeviceApps.listApps(
        includeSystem: true,
        includeIcons: true,
        onlyLaunchable: false,
      );
      final validApps =
          appList
              .where((a) => a.packageName != null && a.appName != null)
              .toList();

      for (final pkg in savedPackages) {
        if (!validApps.any((a) => a.packageName == pkg)) {
          validApps.add(
            AppInfo(appName: null, packageName: pkg, iconBytes: null),
          );
        }
      }

      validApps.sort((a, b) {
        final aSelected = selectedPackages.contains(a.packageName);
        final bSelected = selectedPackages.contains(b.packageName);
        if (aSelected && !bSelected) return -1;
        if (!aSelected && bSelected) return 1;
        return (a.appName ?? '').toLowerCase().compareTo(
          (b.appName ?? '').toLowerCase(),
        );
      });

      if (!mounted) return;
      setState(() {
        apps = validApps;
        _applyFilter();
        isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => isLoading = false);
      showSnackBarGlobal('error', '$e');
    }
  }

  void _applyFilter() {
    final q = _query.toLowerCase();
    filteredApps =
        apps.where((app) {
          if (onlySelected && !selectedPackages.contains(app.packageName)) {
            return false;
          }
          return (app.appName ?? '').toLowerCase().contains(q) ||
              (app.packageName ?? '').toLowerCase().contains(q);
        }).toList();
  }

  void _filterApps(String query) {
    setState(() {
      _query = query;
      _applyFilter();
    });
  }

  Future<void> _saveSelection() async {
    final close = showSnackBarGlobal('load', '正在写入并重启核心…');
    try {
      final checkedPackages =
          apps
              .where((a) => selectedPackages.contains(a.packageName))
              .map((a) => a.packageName!)
              .toSet();
      final data = await subscriptionsLoad();
      final key = isWhitelist ? 'include-package' : 'exclude-package';
      data.remove('include-package');
      data.remove('exclude-package');
      data[key] = checkedPackages.toList();
      await yamlWrite(data, dataPath);

      // 切换订阅会把 data.yaml 里的分流配置写入 config.yaml 并重启内核
      final subs = data['subscriptions'];
      final selectedSub = subs.firstWhere((sub) => sub['select'] == true);
      await subscriptionsSwitch(selectedSub['id']);

      close();
      if (!mounted) return;
      setState(() => savedPackages = selectedPackages.toSet());
      showSnackBarGlobal('success', '已保存并重启核心');
    } catch (e) {
      close();
      showSnackBarGlobal('error', '$e');
    }
  }

  void _resetSelection() {
    setState(() {
      selectedPackages = savedPackages.toSet();
      _applyFilter();
    });
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('分流'),
        actions: [themeToggleButton(context), const SizedBox(width: 4)],
      ),
      body:
          isLoading
              ? const Center(child: CircularProgressIndicator())
              : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Column(
                      children: [
                        SegmentedButton<bool>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(value: false, label: Text('黑名单模式')),
                            ButtonSegment(value: true, label: Text('白名单模式')),
                          ],
                          selected: {isWhitelist},
                          onSelectionChanged:
                              (s) => setState(() => isWhitelist = s.first),
                        ),
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline,
                                size: 18,
                                color: cs.onSurfaceVariant,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  isWhitelist
                                      ? '白名单（include-package）：仅勾选的 ${selectedPackages.length} 个应用走 tun0 代理，其余应用直连'
                                      : '黑名单（exclude-package）：勾选的 ${selectedPackages.length} 个应用绕过 tun0 直连，其余应用走代理',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    height: 1.45,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        SearchBar(
                          hintText: '筛选应用名称或包名',
                          leading: const Icon(Icons.search),
                          onChanged: _filterApps,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              FilterChip(
                                label: const Text('仅看已选'),
                                selected: onlySelected,
                                showCheckmark: false,
                                onSelected:
                                    (v) => setState(() {
                                      onlySelected = v;
                                      _applyFilter();
                                    }),
                              ),
                              Text(
                                '长按应用行复制包名',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView.builder(
                      itemCount: filteredApps.length,
                      itemBuilder: (context, index) {
                        final app = filteredApps[index];
                        final isChecked = selectedPackages.contains(
                          app.packageName,
                        );
                        final iconBytes = app.iconBytes;
                        final pkg = app.packageName ?? '';
                        final displayName = app.appName ?? pkg;

                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 2,
                          ),
                          leading:
                              iconBytes != null
                                  ? ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.memory(
                                      iconBytes,
                                      width: 40,
                                      height: 40,
                                    ),
                                  )
                                  : Icon(
                                    Icons.android,
                                    size: 40,
                                    color: cs.onSurfaceVariant,
                                  ),
                          title: Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            app.appName == null ? '$pkg（本机未安装）' : pkg,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          trailing: Checkbox(
                            value: isChecked,
                            onChanged: (v) => _togglePackage(pkg, v ?? false),
                          ),
                          onTap: () => _togglePackage(pkg, !isChecked),
                          onLongPress: () async {
                            await Clipboard.setData(ClipboardData(text: pkg));
                            showSnackBarGlobal('success', '已复制包名：$pkg');
                          },
                        );
                      },
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                    decoration: BoxDecoration(color: cs.surfaceContainer),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '已选 ${selectedPackages.length} 项',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                isWhitelist
                                    ? 'tun.include-package'
                                    : 'tun.exclude-package',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: _resetSelection,
                          child: const Text('还原'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: _saveSelection,
                          icon: const Icon(Icons.save, size: 19),
                          label: const Text('保存并重启'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 42),
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
    );
  }

  void _togglePackage(String pkg, bool checked) {
    setState(() {
      if (checked) {
        selectedPackages.add(pkg);
      } else {
        selectedPackages.remove(pkg);
      }
      _applyFilter();
    });
  }
}
