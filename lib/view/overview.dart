import 'dart:io';

import 'package:clashroot/service/control.dart';
import 'package:clashroot/service/path.dart';
import 'package:clashroot/service/subscriptions.dart';
import 'package:clashroot/service/yaml.dart';
import 'package:clashroot/view/preview.dart';
import 'package:clashroot/widget.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class OverviewView extends StatefulWidget {
  const OverviewView({super.key});

  @override
  State<OverviewView> createState() => _OverviewViewState();
}

class _OverviewViewState extends State<OverviewView>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => false;

  bool _loadingCore = true;
  bool _switchBusy = false;
  ClashProcessInfo? _proc;
  Map<String, dynamic> _config = {};

  Map<String, dynamic> data = {};
  Map<String, int> updateTimes = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _loadCore() async {
    try {
      final results = await Future.wait([yamlRead(configPath), clashCheck()]);
      final config = results[0] as Map<String, dynamic>;
      final proc = ClashProcessInfo.parse(results[1] as String);
      if (!mounted) return;
      setState(() {
        _config = config;
        _proc = proc;
        _loadingCore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingCore = false);
      showSnackBarGlobal('error', '$e');
    }
  }

  Future<void> _loadTimes() async {
    final list = (data['subscriptions'] as List?) ?? [];
    final ids =
        list.map((e) => e['id']?.toString()).whereType<String>().toList();
    updateTimes = await fileModifiedMs(ids);
  }

  Future<void> _load() async {
    try {
      data = await yamlRead(dataPath);
      await _loadTimes();
      if (mounted) {
        setState(() {});
      }
      await _loadCore();
    } catch (e) {
      showSnackBarGlobal('error', '$e');
    }
  }

  Future<void> _toggleCore(bool run) async {
    if (_switchBusy) return;
    _switchBusy = true;
    final close = showSnackBarGlobal('load', '请稍候...');
    try {
      if (run) {
        await clashStart();
      } else {
        await clashKill();
      }
      close();
      await _load();
    } catch (e) {
      close();
      showSnackBarGlobal('error', '$e');
      await _load();
    } finally {
      _switchBusy = false;
    }
  }

  Future<void> _subscriptionsSwitch(String id) async {
    try {
      setState(() {
        for (final s in data['subscriptions']) {
          s['select'] = s['id'] == id;
          if (s['id'] == id) s.remove('new');
        }
      });
      await subscriptionsSwitch(id);
      await yamlWrite(data, dataPath);
      showSnackBarGlobal('success', '切换完成');
      await _loadCore();
    } catch (e) {
      showSnackBarGlobal('error', '$e');
      await _load();
    }
  }

  Future<void> _subscriptionsRefresh() async {
    try {
      data = await subscriptionsRefresh(data);
      data = await subscriptionsLoad(data);
      await _loadTimes();
      await yamlWrite(data, dataPath);
      final subs = data['subscriptions'];
      if (subs.isNotEmpty) {
        final selectedSub = subs.firstWhere(
          (sub) => sub['select'] == true,
          orElse: () => subs.first,
        );
        await subscriptionsSwitch(selectedSub['id']);
      }
      if (mounted) setState(() {});
      showSnackBarGlobal('success', '刷新完成');
      await _loadCore();
    } catch (e) {
      showSnackBarGlobal('error', '$e');
    }
  }

  Future<void> _subscriptionsAdd(String input) async {
    final close = showSnackBarGlobal('load', '请稍候...');
    try {
      data = await subscriptionsAdd(data, input);
      data = await subscriptionsLoad(data);
      await _loadTimes();
      await yamlWrite(data, dataPath);
      close();
      if (mounted) setState(() {});
      showSnackBarGlobal('success', '全部添加完成');
    } catch (e) {
      close();
      showSnackBarGlobal('error', '$e');
    }
  }

  Future<void> _subscriptionDelete(String id) async {
    try {
      (data['subscriptions'] as List).removeWhere((s) => s['id'] == id);
      await Process.run('su', ['-c', 'rm -f $mainPath/config/$id.yaml']);
      data = await subscriptionsLoad(data);
      await _loadTimes();
      await yamlWrite(data, dataPath);
      if (mounted) setState(() {});
    } catch (e) {
      showSnackBarGlobal('error', '$e');
    }
  }

  Future<void> _refreshSingle(Map<String, dynamic> sub) async {
    final close = showSnackBarGlobal('load', '请稍候...');
    try {
      final downloadResult = await yamlDownload(
        sub['link'],
        data['ua'],
        sub['id'],
        data['timeout'],
      );
      final list = data['subscriptions'] as List;
      final index = list.indexWhere((s) => s['id'] == sub['id']);
      if (index != -1) {
        list[index] = {
          ...Map<String, dynamic>.from(list[index]),
          ...Map<String, dynamic>.from(downloadResult),
        };
      }
      await _loadTimes();
      await yamlWrite(data, dataPath);
      if (sub['select'] == true) {
        await subscriptionsSwitch(sub['id']);
      }
      close();
      if (mounted) setState(() {});
      showSnackBarGlobal('success', '刷新成功');
      if (sub['select'] == true) {
        await _loadCore();
      }
    } catch (e) {
      close();
      showSnackBarGlobal('error', '刷新失败: $e');
    }
  }

  Future<void> _toggleFavorite(Map<String, dynamic> sub) async {
    sub['favorite'] = !(sub['favorite'] == true);
    setState(() {});
    try {
      data = await subscriptionsLoad(data);
      await yamlWrite(data, dataPath);
      if (mounted) setState(() {});
    } catch (e) {
      showSnackBarGlobal('error', '保存失败: $e');
    }
  }

  Future<void> _onMenuSelected(int value, Map<String, dynamic> sub) async {
    switch (value) {
      case 1:
        await _refreshSingle(sub);
        break;
      case 2:
        final ok = await showDialog<bool>(
          context: context,
          builder:
              (ctx) => AlertDialog(
                title: const Text('确认删除'),
                content: Text('确定删除订阅 "${sub['label']}" 吗？'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: Theme.of(ctx).colorScheme.errorContainer,
                      foregroundColor:
                          Theme.of(ctx).colorScheme.onErrorContainer,
                    ),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('确认'),
                  ),
                ],
              ),
        );
        if (ok == true) await _subscriptionDelete(sub['id']);
        break;
      case 3:
        await Clipboard.setData(ClipboardData(text: sub['link']));
        showSnackBarGlobal('success', '链接已复制');
        break;
      case 4:
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ProxyPreviewView(sub: sub)),
        );
        break;
    }
  }

  Future<void> _showAddDialog() async {
    final controller = TextEditingController();
    final links = await showDialog<String>(
      context: context,
      builder:
          (ctx) => AlertDialog(
            title: const Text('添加订阅'),
            content: SizedBox(
              width: double.maxFinite,
              child: TextField(
                controller: controller,
                minLines: 5,
                maxLines: 10,
                decoration: const InputDecoration(
                  hintText: '每行一个订阅地址',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            actions: [
              FilledButton.tonalIcon(
                onPressed: () async {
                  final clip = await Clipboard.getData('text/plain');
                  final text = clip?.text;
                  if (text != null) controller.text = text;
                },
                icon: const Icon(Icons.paste),
                label: const Text('粘贴'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton.icon(
                onPressed: () => Navigator.pop(ctx, controller.text),
                icon: const Icon(Icons.check),
                label: const Text('确认'),
              ),
            ],
          ),
    );
    controller.dispose();
    if (links != null && links.trim().isNotEmpty) {
      await _subscriptionsAdd(links);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final running = _proc?.running ?? false;
    final port = data['port']?.toString() ?? '9090';
    final onHero = running ? cs.onPrimaryContainer : cs.onSurface;

    final tun =
        _config['tun'] is Map
            ? Map<String, dynamic>.from(_config['tun'])
            : <String, dynamic>{};
    final dns =
        _config['dns'] is Map
            ? Map<String, dynamic>.from(_config['dns'])
            : <String, dynamic>{};
    final subs = data['subscriptions'] as List?;

    return Scaffold(
      appBar: AppBar(
        title: const Text('ClashRoot'),
        actions: [
          themeToggleButton(context),
          IconButton(
            tooltip: '刷新状态',
            icon: const Icon(Icons.refresh),
            onPressed: _loadingCore ? null : _load,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          if ((data['subscriptions'] as List?)?.isNotEmpty ?? false) {
            await _subscriptionsRefresh();
          } else {
            await _load();
          }
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          children: [
            // 内核状态 Hero 卡片
            Card(
              margin: EdgeInsets.zero,
              elevation: 0,
              color: running ? cs.primaryContainer : cs.surfaceContainerHigh,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 16, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _loadingCore && _proc == null
                                    ? '检查内核中…'
                                    : (running ? '核心运行中' : '核心已停止'),
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.3,
                                  color: onHero,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Smart (mihomo) 内核',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: onHero.withValues(alpha: 0.72),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Switch(
                          value: running,
                          onChanged: _switchBusy ? null : _toggleCore,
                          thumbIcon: WidgetStateProperty.resolveWith((states) {
                            return states.contains(WidgetState.selected)
                                ? Icon(Icons.check, size: 14, color: cs.primary)
                                : null;
                          }),
                          thumbColor: WidgetStateProperty.resolveWith((states) {
                            return states.contains(WidgetState.selected)
                                ? cs.onPrimary
                                : cs.outline;
                          }),
                          trackColor: WidgetStateProperty.resolveWith((states) {
                            return states.contains(WidgetState.selected)
                                ? cs.primary
                                : cs.surfaceContainerHighest;
                          }),
                          trackOutlineColor: const WidgetStatePropertyAll(
                            Colors.transparent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (tun['device'] != null)
                          _miniTag('${tun['device']}', onHero),
                        if (tun['stack'] != null)
                          _miniTag('${tun['stack']}', onHero),
                        if (dns['enhanced-mode'] != null)
                          _miniTag('${dns['enhanced-mode']}', onHero),
                        _miniTag('端口 $port', onHero),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Divider(
                        height: 1,
                        color: onHero.withValues(alpha: 0.14),
                      ),
                    ),
                    Row(
                      children: [
                        _heroStat(
                          '进程 PID',
                          running ? (_proc?.pid ?? '--') : '--',
                          onHero,
                        ),
                        _heroStat(
                          '内存 VmRSS',
                          running ? (_proc?.rss ?? '--') : '--',
                          onHero,
                        ),
                        _heroStat('控制端口', port, onHero),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            Padding(
              padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '订阅',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                  Text(
                    '点按切换，下拉批量更新',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            if (subs == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              for (final sub in subs)
                _buildSubCard(context, sub as Map<String, dynamic>),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        color: cs.surfaceContainer,
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: openClashWebUi,
                icon: const Icon(Icons.language, size: 19),
                label: const Text('WebUI'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 46),
                  side: BorderSide(color: cs.outlineVariant),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton.icon(
                onPressed: _showAddDialog,
                icon: const Icon(Icons.add, size: 19),
                label: const Text('添加订阅'),
                style: FilledButton.styleFrom(minimumSize: const Size(0, 46)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniTag(String text, Color onColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: onColor.withValues(alpha: 0.05),
        border: Border.all(color: onColor.withValues(alpha: 0.14)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: onColor.withValues(alpha: 0.88),
          height: 1.2,
        ),
      ),
    );
  }

  Widget _heroStat(String label, String value, Color onColor) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: onColor.withValues(alpha: 0.7),
              height: 1.3,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
                color: onColor,
                height: 1.2,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSubCard(BuildContext context, Map<String, dynamic> sub) {
    final cs = Theme.of(context).colorScheme;
    final totalValue = (sub['total'] as num?)?.toInt() ?? 0;
    final upload = (sub['upload'] as num?)?.toInt() ?? 0;
    final download = (sub['download'] as num?)?.toInt() ?? 0;
    final expire = (sub['expire'] as num?)?.toInt() ?? 0;
    final isSelected = sub['select'] == true;
    final favorite = sub['favorite'] == true;

    final fg = cs.onSurface;
    final muted = cs.onSurfaceVariant;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      color: cs.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color:
              isSelected
                  ? cs.primary
                  : cs.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: InkWell(
        onTap: () => _subscriptionsSwitch(sub['id'].toString()),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (isSelected) ...[
                    Icon(Icons.check_circle, size: 19, color: cs.primary),
                    const SizedBox(width: 6),
                  ],
                  if (sub['new'] == true)
                    Container(
                      width: 8,
                      height: 8,
                      margin: const EdgeInsets.only(right: 6),
                      decoration: const BoxDecoration(
                        color: Colors.red,
                        shape: BoxShape.circle,
                      ),
                    ),
                  Expanded(
                    child: Text(
                      '${sub['label']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: fg,
                        fontWeight:
                            isSelected ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: favorite ? '取消收藏' : '收藏置顶',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      favorite ? Icons.star : Icons.star_border,
                      size: 22,
                      color: favorite ? cs.primary : cs.outlineVariant,
                    ),
                    onPressed: () => _toggleFavorite(sub),
                  ),
                  PopupMenuButton<int>(
                    icon: Icon(Icons.more_vert, size: 20, color: fg),
                    onSelected: (v) => _onMenuSelected(v, sub),
                    itemBuilder:
                        (_) => const [
                          PopupMenuItem(
                            value: 1,
                            child: Row(
                              children: [
                                Icon(Icons.refresh, size: 18),
                                SizedBox(width: 8),
                                Text('刷新'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 2,
                            child: Row(
                              children: [
                                Icon(Icons.delete, size: 18),
                                SizedBox(width: 8),
                                Text('删除'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 3,
                            child: Row(
                              children: [
                                Icon(Icons.copy, size: 18),
                                SizedBox(width: 8),
                                Text('复制'),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 4,
                            child: Row(
                              children: [
                                Icon(Icons.visibility_outlined, size: 18),
                                SizedBox(width: 8),
                                Text('预览'),
                              ],
                            ),
                          ),
                        ],
                  ),
                ],
              ),
              const SizedBox(height: 2),
              TrafficBar(upload: upload, download: download, total: totalValue),
              const SizedBox(height: 8),
              Text(
                totalValue == 0
                    ? '流量额度未知'
                    : '↑ ${formatSize(upload)}    ↓ ${formatSize(download)}    共 ${formatSize(totalValue)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: muted, height: 1.35),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '上次更新: ${formatTimeAgo(updateTimes[sub['id']] ?? 0)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: muted,
                        height: 1.35,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    expire == 0
                        ? '到期时间: ∞'
                        : '到期时间: ${DateTime.fromMillisecondsSinceEpoch(expire * 1000).toString().split(' ')[0]}',
                    maxLines: 1,
                    style: TextStyle(fontSize: 12, color: muted, height: 1.35),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
