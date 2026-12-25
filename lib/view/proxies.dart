import 'dart:convert';
import 'dart:io';

import 'package:clashroot/service/path.dart';
import 'package:clashroot/service/yaml.dart';
import 'package:flutter/material.dart';

class ProxiesView extends StatefulWidget {
  const ProxiesView({super.key});

  @override
  State<ProxiesView> createState() => _ProxiesViewState();
}

class GroupSection {
  final Map<String, dynamic> info;
  final List<String> members;

  GroupSection(this.info, this.members);

  String get name => (info['name'] ?? '').toString();
  String get testUrl => info['testUrl']?.toString() ?? '';
}

class _HeaderEntry {
  final GroupSection group;
  _HeaderEntry(this.group);
}

class _NodeEntry {
  final GroupSection group;
  final String name;
  _NodeEntry(this.group, this.name);
}

/// 与 WebUI 对齐：优先取当前组测速 URL 在 extra 里的成功记录，其次任意 extra 成功记录，
/// 再其次已失败的 extra 记录，最后才回退顶层 history（顶层 alive 只代表最后一次任意 URL 测试，不可直接用于存活统计）
class _PickedDelay {
  final String label;
  final List history;
  final bool? alive;

  _PickedDelay(this.label, this.history, [this.alive]);

  int? get latestDelay {
    if (history.isEmpty || history.last is! Map) return null;
    return ((history.last as Map)['delay'] as num?)?.toInt();
  }

  bool get isAlive {
    if (alive != null) return alive!;
    final d = latestDelay;
    return d != null && d > 0;
  }
}

class _ProxiesViewState extends State<ProxiesView>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => false;

  final HttpClient _client = HttpClient();

  bool _disposed = false;
  Future<void>? _loading;

  List<GroupSection> groups = [];
  Map<String, Map<String, dynamic>> proxies = {};

  /// 存「已折叠」的组名，默认空集合即全部默认展开，刷新后保留手动折叠状态
  final Set<String> collapsedGroups = {};

  bool isWaiting = true;
  bool isRefreshing = false;
  int timeout = 3000;

  @override
  void dispose() {
    _disposed = true;
    _client.close(force: true);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  /// 请求失败就一直重试，核心没起来或还没加载完节点时不会放弃
  Future<HttpClientResponse> _get(Uri uri, String secret) async {
    while (!_disposed) {
      try {
        final req = await _client.getUrl(uri);
        req.headers.set('Authorization', 'Bearer $secret');
        return await req.close();
      } catch (_) {}

      await Future.delayed(const Duration(milliseconds: 500));
    }

    throw Exception('页面已关闭');
  }

  Future<Map<String, dynamic>> _getJson(Uri uri, String secret) async {
    while (!_disposed) {
      try {
        final res = await _get(uri, secret);
        final body = await res.transform(utf8.decoder).join();

        if (res.statusCode == 200) {
          final data = json.decode(body);
          if (data is Map<String, dynamic>) return data;
        }
      } catch (_) {}

      await Future.delayed(const Duration(milliseconds: 500));
    }

    throw Exception('页面已关闭');
  }

  Future<void> _refresh() {
    return _loading ??= _doLoad().whenComplete(() => _loading = null);
  }

  Future<void> _doLoad() async {
    if (mounted) setState(() => isRefreshing = true);

    try {
      while (!_disposed) {
        try {
          // 只从 data.yaml 读取连接 API 所需的端口/密钥和延迟配色超时，不读 config.yaml 或订阅文件
          final settings = await yamlRead(dataPath);
          final port = settings['port'].toString();
          final secret = settings['secret']?.toString() ?? '';
          timeout = ((settings['testtimeout'] as num?)?.toInt() ?? 3000).clamp(
            1,
            1 << 30,
          );

          final base = 'http://127.0.0.1:$port';
          final proxiesData = await _getJson(
            Uri.parse('$base/proxies'),
            secret,
          );
          if (_disposed) return;

          final rawProxies = proxiesData['proxies'];
          if (rawProxies is! Map || rawProxies.isEmpty) {
            await Future.delayed(const Duration(milliseconds: 500));
            continue;
          }

          final proxiesMap = <String, Map<String, dynamic>>{
            for (final e in rawProxies.entries)
              if (e.value is Map)
                e.key.toString(): Map<String, dynamic>.from(e.value as Map),
          };

          // /group 直接返回核心按配置顺序排列的全部代理组（含 all、now、testUrl 等）
          final groupData = await _getJson(Uri.parse('$base/group'), secret);
          if (_disposed) return;

          final sections = <GroupSection>[
            for (final item in (groupData['proxies'] as List? ?? []))
              if (item is Map &&
                  (item['name']?.toString() ?? '').isNotEmpty &&
                  item['name'] != 'GLOBAL')
                GroupSection(
                  <String, dynamic>{
                    ...proxiesMap[item['name']] ?? const {},
                    ...Map<String, dynamic>.from(item),
                  },
                  ((item['all'] as List?) ?? [])
                      .map((e) => e.toString())
                      .toList(),
                ),
          ];

          // 核心刚启动或 provider 还没拉完时组内成员会是空的，空名单继续等
          if (sections.isEmpty || !sections.any((g) => g.members.isNotEmpty)) {
            await Future.delayed(const Duration(milliseconds: 500));
            continue;
          }

          if (mounted) {
            setState(() {
              proxies = proxiesMap;
              groups = sections;
              isWaiting = false;
            });
          }
          return;
        } catch (_) {}

        await Future.delayed(const Duration(milliseconds: 500));
      }
    } finally {
      if (mounted) setState(() => isRefreshing = false);
    }
  }

  void _toggleGroup(String name) {
    setState(() {
      if (!collapsedGroups.remove(name)) {
        collapsedGroups.add(name);
      }
    });
  }

  List _historyOf(Map entry) {
    final h = entry['history'];
    return h is List ? h : const [];
  }

  bool _hasPositiveDelay(List h) {
    return h.any((e) => e is Map && ((e['delay'] as num?) ?? 0) > 0);
  }

  _PickedDelay _pickDelay(Map<String, dynamic> info, String groupTestUrl) {
    bool? entryAlive(Map v) {
      final a = v['alive'];
      return a is bool ? a : null;
    }

    bool entrySucceeded(Map v, List h) {
      return v['alive'] == true || _hasPositiveDelay(h);
    }

    final extra = info['extra'];
    if (extra is Map) {
      // 1. 本组测速 URL 在 extra 中为存活
      final exact = extra[groupTestUrl];
      if (groupTestUrl.isNotEmpty && exact is Map) {
        final h = _historyOf(exact);
        if (entrySucceeded(exact, h)) {
          return _PickedDelay(groupTestUrl, h, entryAlive(exact));
        }
      }

      // 2. 其他测速 URL 的 extra 为存活（节点可能只被 provider 或其他组测过）
      for (final e in extra.entries) {
        if (e.value is Map) {
          final v = e.value as Map;
          final h = _historyOf(v);
          if (entrySucceeded(v, h)) {
            return _PickedDelay('${e.key}', h, entryAlive(v));
          }
        }
      }

      // 3. 本组测速 URL 有失败记录（显示超时而不是无记录）
      if (groupTestUrl.isNotEmpty && exact is Map) {
        final h = _historyOf(exact);
        if (h.isNotEmpty) {
          return _PickedDelay(groupTestUrl, h, entryAlive(exact));
        }
      }

      // 4. 任意 extra 有记录
      for (final e in extra.entries) {
        if (e.value is Map) {
          final v = e.value as Map;
          final h = _historyOf(v);
          if (h.isNotEmpty) {
            return _PickedDelay('${e.key}', h, entryAlive(v));
          }
        }
      }
    }

    // 5. extra 为空时回退顶层 history，此时按延迟是否大于 0 判断
    final h = info['history'];
    return _PickedDelay('默认 history', h is List ? h : const []);
  }

  Color _delayColor(BuildContext context, int? delay) {
    final cs = Theme.of(context).colorScheme;

    if (delay == null) return cs.outline;
    if (delay <= 0 || delay >= timeout) return cs.error;

    final limit = timeout > 0 ? timeout : 3000;
    final t = 1 - (delay / limit).clamp(0.0, 1.0);
    return Color.lerp(cs.error, cs.primary, t)!;
  }

  String _formatTime(dynamic value) {
    final dt = DateTime.tryParse('$value')?.toLocal();
    if (dt == null) return '$value';
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    final s = dt.second.toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  Widget _tag(BuildContext context, String text, {Color? color}) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color:
            color != null
                ? color.withValues(alpha: 0.14)
                : cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: color ?? cs.onSurface),
      ),
    );
  }

  List<Widget> _scalarTags(
    BuildContext context,
    Map<String, dynamic> map,
    Set<String> skip,
  ) {
    final tags = <Widget>[];
    for (final e in map.entries) {
      if (skip.contains(e.key)) continue;
      final v = e.value;
      if (v is String) {
        if (v.isNotEmpty) {
          tags.add(_tag(context, '${e.key}: $v'));
        }
      } else if (v is num || v is bool) {
        tags.add(_tag(context, '${e.key}: $v'));
      }
    }
    return tags;
  }

  Widget _historyChips(BuildContext context, List history) {
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final item in history.reversed.take(5))
          if (item is Map)
            _tag(
              context,
              '${_formatTime(item['time'])}  ${((item['delay'] as num?) ?? 0) > 0 ? '${(item['delay'] as num).toInt()} ms' : '超时'}',
              color: _delayColor(context, (item['delay'] as num?)?.toInt()),
            ),
      ],
    );
  }

  List<Widget> _extraBlocks(
    BuildContext context,
    dynamic extra,
    String groupTestUrl,
  ) {
    if (extra is! Map || extra.isEmpty) return const [];

    final cs = Theme.of(context).colorScheme;
    final blocks = <Widget>[];

    for (final e in extra.entries) {
      if (e.value is! Map) continue;
      final v = Map<String, dynamic>.from(e.value as Map);
      final h = _historyOf(v);
      final alive = v['alive'];
      final moreTags = _scalarTags(context, v, const {'alive', 'history'});

      blocks.add(const SizedBox(height: 8));
      blocks.add(
        Text(
          '${e.key}${e.key == groupTestUrl ? '（本组测速地址）' : ''}',
          style: TextStyle(
            fontSize: 11,
            color: cs.secondary,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
      blocks.add(const SizedBox(height: 4));
      blocks.add(
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            if (alive != null)
              _tag(
                context,
                'extra alive: $alive',
                color: alive == true ? cs.primary : cs.error,
              ),
            ...moreTags,
          ],
        ),
      );
      if (h.isNotEmpty) {
        blocks.add(const SizedBox(height: 4));
        blocks.add(_historyChips(context, h));
      }
    }

    return blocks;
  }

  Widget _buildGroupHeader(BuildContext context, GroupSection group) {
    final cs = Theme.of(context).colorScheme;
    final isCollapsed = collapsedGroups.contains(group.name);
    final members = group.members;
    final now = group.info['now']?.toString() ?? '';
    final groupTestUrl = group.testUrl;

    final aliveCount =
        members.where((m) {
          final info = proxies[m];
          return info != null && _pickDelay(info, groupTestUrl).isAlive;
        }).length;
    final t =
        members.isEmpty ? 0.0 : (aliveCount / members.length).clamp(0.0, 1.0);
    final aliveColor = Color.lerp(cs.error, cs.primary, t)!;

    final tags = <Widget>[
      ..._scalarTags(context, group.info, const {
        'name',
        'id',
        'type',
        'alive',
        'all',
        'now',
        'history',
        'extra',
      }),
    ];

    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      color: cs.surface,
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => _toggleGroup(group.name),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        isCollapsed ? Icons.chevron_right : Icons.expand_more,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          group.name,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _tag(
                        context,
                        '存活 $aliveCount/${members.length}',
                        color: aliveColor,
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    [
                      if (group.info['type'] != null)
                        '类型: ${group.info['type']}',
                      if (group.info['alive'] != null)
                        'alive: ${group.info['alive']}',
                      '${members.length} 个成员',
                      if (now.isNotEmpty) 'now: $now',
                    ].join(' · '),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          if (!isCollapsed)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (tags.isNotEmpty)
                    Wrap(spacing: 6, runSpacing: 6, children: tags),
                  if (group.info['history'] is List &&
                      (group.info['history'] as List).isNotEmpty) ...[
                    const SizedBox(height: 6),
                    _historyChips(context, group.info['history'] as List),
                  ],
                  ..._extraBlocks(context, group.info['extra'], groupTestUrl),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildNodeCard(BuildContext context, GroupSection group, String name) {
    final cs = Theme.of(context).colorScheme;
    final info = proxies[name] ?? <String, dynamic>{};
    final isCurrent = group.info['now']?.toString() == name;
    final isGroupNode = info['all'] is List;

    final picked = _pickDelay(info, group.testUrl);
    final delay = picked.latestDelay;
    final isAlive = picked.isAlive;
    final delayColor =
        delay == null
            ? cs.outline
            : (isAlive ? _delayColor(context, delay) : cs.error);

    final tags = <Widget>[
      if (info['type'] != null) _tag(context, 'type: ${info['type']}'),
      if (info['alive'] != null)
        _tag(
          context,
          '顶层 alive: ${info['alive']}',
          color: info['alive'] == true ? cs.primary : cs.error,
        ),
      ..._scalarTags(context, info, const {
        'name',
        'id',
        'type',
        'alive',
        'history',
        'extra',
        'now',
        'all',
      }),
      if (info['now'] != null) _tag(context, 'now: ${info['now']}'),
      if (info['all'] is List)
        _tag(context, 'all 成员数: ${(info['all'] as List).length}'),
    ];

    final topHistory = info['history'];
    final showTopHistory =
        topHistory is List &&
        topHistory.isNotEmpty &&
        !identical(topHistory, picked.history);

    return Card(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: isCurrent ? BorderSide(color: cs.primary) : BorderSide.none,
      ),
      color:
          isCurrent ? cs.primaryContainer.withValues(alpha: 0.35) : cs.surface,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 5, right: 8),
                  child: Icon(Icons.circle, size: 10, color: delayColor),
                ),
                Expanded(
                  child: Text(
                    name,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                if (isCurrent)
                  Padding(
                    padding: const EdgeInsets.only(right: 8, top: 1),
                    child: _tag(context, '当前', color: cs.primary),
                  ),
                if (!isGroupNode)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _tag(
                      context,
                      isAlive ? 'alive: true' : 'alive: false',
                      color: isAlive ? cs.primary : cs.error,
                    ),
                  ),
                if (!isGroupNode)
                  Text(
                    delay == null ? '无记录' : (delay <= 0 ? '超时' : '$delay ms'),
                    style: TextStyle(
                      color: delayColor,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: tags),
            if (!isGroupNode && picked.history.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '参考延迟记录 · 来源: ${picked.label}（共 ${picked.history.length} 次，最近 5 次）',
                style: TextStyle(fontSize: 11, color: cs.secondary),
              ),
              const SizedBox(height: 4),
              _historyChips(context, picked.history),
            ],
            if (showTopHistory) ...[
              const SizedBox(height: 8),
              Text(
                '顶层 history（共 ${topHistory.length} 次，最近 5 次）',
                style: TextStyle(fontSize: 11, color: cs.secondary),
              ),
              const SizedBox(height: 4),
              _historyChips(context, topHistory),
            ],
            ..._extraBlocks(context, info['extra'], group.testUrl),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final cs = Theme.of(context).colorScheme;

    final entries = <Object>[];
    for (final g in groups) {
      entries.add(_HeaderEntry(g));
      if (!collapsedGroups.contains(g.name)) {
        for (final m in g.members) {
          entries.add(_NodeEntry(g, m));
        }
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('节点')),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child:
            isWaiting
                ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  children: [
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: cs.primary,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '等待核心响应…（失败自动重试）',
                                style: TextStyle(color: cs.secondary),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                )
                : ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.only(top: 4, bottom: 80),
                  itemCount: entries.length,
                  itemBuilder: (context, index) {
                    final item = entries[index];
                    if (item is _HeaderEntry) {
                      return _buildGroupHeader(context, item.group);
                    }
                    final node = item as _NodeEntry;
                    return _buildNodeCard(context, node.group, node.name);
                  },
                ),
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: '刷新状态（不测速）',
        onPressed: isRefreshing ? null : _refresh,
        child:
            isRefreshing
                ? SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: cs.primary,
                  ),
                )
                : const Icon(Icons.refresh),
      ),
    );
  }
}
