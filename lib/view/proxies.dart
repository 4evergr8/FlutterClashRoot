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

class _ProxiesViewState extends State<ProxiesView>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => false;

  final HttpClient _client = HttpClient();

  bool _disposed = false;
  Future<void>? _loading;

  List<GroupSection> groups = [];
  Map<String, Map<String, dynamic>> nodes = {};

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
          // data.yaml 只读端口/密钥/延迟配色超时；config.yaml 只借 proxy-groups 组名做排序（组与节点内容全走 API）
          final settings = await yamlRead(dataPath);
          final port = settings['port'].toString();
          final secret = settings['secret']?.toString() ?? '';
          timeout = ((settings['testtimeout'] as num?)?.toInt() ?? 3000).clamp(
            1,
            1 << 30,
          );

          final base = 'http://127.0.0.1:$port';
          final groupData = await _getJson(Uri.parse('$base/group'), secret);
          if (_disposed) return;

          // 节点的完整对象在各 provider 的 proxies 数组里
          final providerData = await _getJson(
            Uri.parse('$base/providers/proxies'),
            secret,
          );
          if (_disposed) return;

          final providerNodes = <String, Map<String, dynamic>>{};
          final rawProviders = providerData['providers'];
          if (rawProviders is Map) {
            for (final pv in rawProviders.values) {
              if (pv is Map && pv['proxies'] is List) {
                for (final n in pv['proxies'] as List) {
                  if (n is Map && n['name'] != null) {
                    providerNodes[n['name']
                        .toString()] = Map<String, dynamic>.from(n);
                  }
                }
              }
            }
          }

          final groupApiByName = <String, Map<String, dynamic>>{
            for (final item in (groupData['proxies'] as List? ?? []))
              if (item is Map && item['name'] != null)
                item['name'].toString(): Map<String, dynamic>.from(item),
          };

          // /group 底层是 Go map 遍历，每次返回的组顺序都是随机的；按 config.yaml 组名顺序排列
          final config = await yamlRead(configPath);
          final configOrder = <String>[
            for (final g in (config['proxy-groups'] as List? ?? []))
              if (g is Map && g['name'] != null) g['name'].toString(),
          ];
          final orderedNames = <String>[
            ...configOrder.where(groupApiByName.containsKey),
            ...groupApiByName.keys.where((n) => !configOrder.contains(n)),
          ];

          final sections = <GroupSection>[
            for (final name in {...orderedNames}.toList())
              if (name != 'GLOBAL')
                GroupSection(
                  groupApiByName[name]!,
                  ((groupApiByName[name]!['all'] as List?) ?? [])
                      .map((e) => e.toString())
                      .toList(),
                ),
          ];

          // 核心刚启动或 provider 还没拉完时节点列表为空，继续重试等待
          if (sections.isEmpty ||
              !sections.any((g) => g.members.isNotEmpty) ||
              providerNodes.isEmpty) {
            await Future.delayed(const Duration(milliseconds: 500));
            continue;
          }

          if (mounted) {
            setState(() {
              nodes = providerNodes;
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

  /// 只取当前组测速链接在 extra 里的记录，不做跨链接、顶层 alive 或延迟回退
  ({bool? alive, List history}) _linkState(
    Map<String, dynamic> info,
    String groupTestUrl,
  ) {
    final extra = info['extra'];
    final entry =
        groupTestUrl.isNotEmpty && extra is Map ? extra[groupTestUrl] : null;
    if (entry is! Map) return (alive: null, history: const []);

    final a = entry['alive'];
    return (alive: a is bool ? a : null, history: _historyOf(entry));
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
          final info = nodes[m];
          return info != null && _linkState(info, groupTestUrl).alive == true;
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
                        '组 alive: ${group.info['alive']}',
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
    final info = nodes[name] ?? <String, dynamic>{};
    final isCurrent = group.info['now']?.toString() == name;
    final isGroupNode = info['all'] is List;

    final link = _linkState(info, group.testUrl);
    final linkAlive = link.alive;
    final linkHistory = link.history;
    final delay =
        linkHistory.isEmpty || linkHistory.last is! Map
            ? null
            : ((linkHistory.last as Map)['delay'] as num?)?.toInt();
    final aliveBadgeColor =
        linkAlive == null ? cs.outline : (linkAlive ? cs.primary : cs.error);
    final delayColor = _delayColor(context, delay);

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
        !identical(topHistory, linkHistory);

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
                  child: Icon(Icons.circle, size: 10, color: aliveBadgeColor),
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
                      linkAlive == null
                          ? '未测'
                          : (linkAlive ? 'alive: true' : 'alive: false'),
                      color: aliveBadgeColor,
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
            if (!isGroupNode && linkHistory.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '本组测速链接记录 · ${group.testUrl}（共 ${linkHistory.length} 次，最近 5 次）',
                style: TextStyle(fontSize: 11, color: cs.secondary),
              ),
              const SizedBox(height: 4),
              _historyChips(context, linkHistory),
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
