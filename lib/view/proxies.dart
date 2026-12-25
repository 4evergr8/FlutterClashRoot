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
  final Map<String, dynamic> config;
  final Map<String, dynamic> info;
  final List<String> members;

  GroupSection(this.config, this.info, this.members);

  String get name => (info['name'] ?? config['name'] ?? '').toString();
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

  static const _groupTypes = {
    'Selector',
    'URLTest',
    'Fallback',
    'LoadBalance',
    'Relay',
    'Smart',
  };

  /// 订阅 yaml 中允许展示的节点字段（白名单，避免泄露 password/uuid 等凭据）
  static const _defKeys = [
    'type',
    'network',
    'tls',
    'sni',
    'servername',
    'cipher',
    'flow',
    'encryption',
    'skip-cert-verify',
    'ip-version',
  ];

  final HttpClient _client = HttpClient();

  bool _disposed = false;
  Future<void>? _loading;

  List<GroupSection> groups = [];
  Map<String, Map<String, dynamic>> proxies = {};
  Map<String, Map<String, dynamic>> nodeDefs = {};
  Map<String, Map<String, dynamic>> providerInfos = {};

  /// 存「已折叠」的组名，默认空集合即全部默认展开，刷新后也能保留手动折叠状态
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

  Future<Map<String, Map<String, dynamic>>> _fetchProxies(
    int port,
    String secret,
  ) async {
    while (!_disposed) {
      try {
        final res = await _get(
          Uri.parse('http://127.0.0.1:$port/proxies'),
          secret,
        );
        final body = await res.transform(utf8.decoder).join();

        if (res.statusCode == 200) {
          final jsonData = json.decode(body) as Map<String, dynamic>;
          final raw = jsonData['proxies'];

          if (raw is Map && raw.isNotEmpty) {
            return {
              for (final e in raw.entries)
                if (e.value is Map)
                  e.key.toString(): Map<String, dynamic>.from(e.value as Map),
            };
          }
        }
      } catch (_) {}

      await Future.delayed(const Duration(milliseconds: 500));
    }

    throw Exception('页面已关闭');
  }

  Future<Map<String, dynamic>> _fetchProviders(int port, String secret) async {
    try {
      final res = await _get(
        Uri.parse('http://127.0.0.1:$port/providers/proxies'),
        secret,
      );
      final body = await res.transform(utf8.decoder).join();
      final jsonData = json.decode(body) as Map<String, dynamic>;
      return (jsonData['providers'] as Map?)?.cast<String, dynamic>() ?? {};
    } catch (_) {
      return {};
    }
  }

  /// 从 config.yaml 的 proxies 和各 proxy-providers 的 path 文件里收集节点静态配置（server/port/network 等）
  Future<Map<String, Map<String, dynamic>>> _fetchNodeDefs(
    Map<String, dynamic> config,
  ) async {
    final defs = <String, Map<String, dynamic>>{};

    void addAll(dynamic list) {
      if (list is! List) return;
      for (final e in list) {
        if (e is Map && e['name'] != null) {
          defs[e['name'].toString()] = Map<String, dynamic>.from(e);
        }
      }
    }

    addAll(config['proxies']);

    final providers = config['proxy-providers'];
    if (providers is Map) {
      for (final p in providers.values) {
        if (p is! Map || p['path'] == null) continue;
        final rawPath = p['path'].toString();
        if (rawPath.isEmpty) continue;

        final fullPath =
            rawPath.startsWith('/')
                ? rawPath
                : '$mainPath/${rawPath.replaceFirst(RegExp(r'^\./'), '')}';

        try {
          final yaml = await yamlRead(fullPath);
          addAll(yaml['proxies']);
        } catch (_) {}
      }
    }

    return defs;
  }

  Future<void> _refresh() {
    return _loading ??= _doLoad().whenComplete(() => _loading = null);
  }

  Future<void> _doLoad() async {
    if (mounted) setState(() => isRefreshing = true);

    try {
      while (!_disposed) {
        try {
          final settings = await yamlRead(dataPath);
          final port = int.parse(settings['port'].toString());
          final secret = settings['secret']?.toString() ?? '';
          timeout = ((settings['testtimeout'] as num?)?.toInt() ?? 3000).clamp(
            1,
            1 << 30,
          );

          // 只读取核心已有的状态与历史延迟，绝不调用延迟测试接口
          final proxiesMap = await _fetchProxies(port, secret);
          if (_disposed) return;

          final config = await yamlRead(configPath);
          final groupConfigs = <Map<String, dynamic>>[
            for (final g in (config['proxy-groups'] as List? ?? []))
              if (g is Map) Map<String, dynamic>.from(g),
          ];

          final names = <String>[
            for (final g in groupConfigs)
              if (g['name'] != null) g['name'].toString(),
          ];

          // 配置之外核心返回的非 GLOBAL 代理组也一并列出
          for (final e in proxiesMap.entries) {
            if (_groupTypes.contains(e.value['type']) &&
                e.key != 'GLOBAL' &&
                !names.contains(e.key)) {
              names.add(e.key);
            }
          }

          final configByName = {
            for (final g in groupConfigs) g['name'].toString(): g,
          };
          final sections = <GroupSection>[
            for (final name in names)
              GroupSection(
                configByName[name] ?? {'name': name},
                proxiesMap[name] ?? {'name': name},
                ((proxiesMap[name]?['all'] as List?) ??
                        (configByName[name]?['proxies'] as List?) ??
                        [])
                    .map((e) => e.toString())
                    .toList(),
              ),
          ];

          // 核心刚启动或 provider 还没拉完时组内成员会是空的，空名单继续等
          if (sections.isNotEmpty &&
              sections.any((g) => g.members.isNotEmpty)) {
            final defs = await _fetchNodeDefs(config);
            final rawProviders = await _fetchProviders(port, secret);

            if (_disposed) return;

            if (mounted) {
              setState(() {
                proxies = proxiesMap;
                groups = sections;
                nodeDefs = defs;
                providerInfos = {
                  for (final e in rawProviders.entries)
                    if (e.value is Map)
                      e.key.toString(): Map<String, dynamic>.from(
                        e.value as Map,
                      ),
                };
                isWaiting = false;
              });
            }
            return;
          }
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

  int? _latestDelay(Map<String, dynamic> info) {
    final h = info['history'];
    if (h is List && h.isNotEmpty && h.last is Map) {
      return ((h.last as Map)['delay'] as num?)?.toInt();
    }
    return null;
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
        if (v.isNotEmpty) tags.add(_tag(context, '${e.key}: $v'));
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

  String _providerSummary(Map<String, dynamic> p) {
    final parts = <String>[];
    if (p['vehicleType'] != null) parts.add('类型: ${p['vehicleType']}');

    final updated = DateTime.tryParse('${p['updatedAt']}');
    if (updated != null && updated.year > 1) {
      final l = updated.toLocal();
      final date =
          '${l.year}-${l.month.toString().padLeft(2, '0')}-${l.day.toString().padLeft(2, '0')}';
      parts.add('更新: $date ${_formatTime(p['updatedAt'])}');
    }

    if (p['testUrl'] != null && '${p['testUrl']}'.isNotEmpty) {
      parts.add('测速地址: ${p['testUrl']}');
    }
    if (p['expectedStatus'] != null && '${p['expectedStatus']}'.isNotEmpty) {
      parts.add('期望状态码: ${p['expectedStatus']}');
    }

    return parts.join('  ');
  }

  Widget _buildGroupHeader(BuildContext context, GroupSection group) {
    final cs = Theme.of(context).colorScheme;
    final isCollapsed = collapsedGroups.contains(group.name);
    final members = group.members;
    final now = group.info['now']?.toString() ?? '';

    final aliveCount =
        members.where((m) => proxies[m]?['alive'] == true).length;
    final t =
        members.isEmpty ? 0.0 : (aliveCount / members.length).clamp(0.0, 1.0);
    final aliveColor = Color.lerp(cs.error, cs.primary, t)!;

    // 组配置字段（除 name/proxies 外全部展示，use 等列表拼成一行）
    final configFields = <String, dynamic>{};
    for (final e in group.config.entries) {
      if (e.key == 'name' || e.key == 'proxies') continue;
      final v = e.value;
      if (v is List) {
        if (v.isNotEmpty) configFields[e.key] = v.join(', ');
      } else {
        configFields[e.key] = v;
      }
    }

    final configuredProxies = group.config['proxies'] as List?;
    if (configuredProxies != null && configuredProxies.isNotEmpty) {
      configFields['指定节点数'] = configuredProxies.length;
    }

    final skipInfo = <String>{
      'name',
      'type',
      'alive',
      'all',
      'now',
      'history',
      'extra',
      'icon',
      'id',
      'hidden',
      ...group.config.keys,
      if (group.config.containsKey('url')) 'testUrl',
      if (group.config.containsKey('expected-status')) 'expectedStatus',
    };

    final tags = <Widget>[
      if (group.info['alive'] != null)
        _tag(
          context,
          'alive: ${group.info['alive']}',
          color: group.info['alive'] == true ? cs.primary : cs.error,
        ),
      ..._scalarTags(context, configFields, const {}),
      ..._scalarTags(context, group.info, skipInfo),
    ];

    final useNames =
        ((group.config['use'] as List?) ?? [])
            .map((e) => e.toString())
            .toList();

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
                      '类型: ${group.info['type'] ?? group.config['type'] ?? '-'}',
                      '${members.length} 个节点',
                      if (now.isNotEmpty) '当前: $now',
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
                  for (final pName in useNames)
                    if (providerInfos[pName] != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Provider $pName: ${_providerSummary(providerInfos[pName]!)}',
                        style: TextStyle(fontSize: 11, color: cs.secondary),
                      ),
                    ],
                  if (group.info['history'] is List &&
                      (group.info['history'] as List).isNotEmpty) ...[
                    const SizedBox(height: 6),
                    _historyChips(context, group.info['history'] as List),
                  ],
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
    final def = nodeDefs[name] ?? <String, dynamic>{};
    final isCurrent = group.info['now']?.toString() == name;
    final isGroupNode = info['all'] is List;
    final delay = _latestDelay(info);
    final delayColor = _delayColor(context, delay);
    final alive = info['alive'] as bool?;

    final dotColor =
        alive == true ? cs.primary : (alive == false ? cs.error : cs.outline);

    final tags = <Widget>[
      _tag(context, 'type: ${info['type'] ?? def['type'] ?? '-'}'),
      if (alive != null)
        _tag(context, 'alive: $alive', color: alive ? cs.primary : cs.error),
      ..._scalarTags(context, info, const {
        'name',
        'type',
        'alive',
        'history',
        'extra',
        'icon',
        'id',
        'now',
        'all',
        'routing-mark',
      }),
      if ((info['routing-mark'] as num? ?? 0) != 0)
        _tag(context, 'routing-mark: ${info['routing-mark']}'),
    ];

    if (info['now'] != null) tags.add(_tag(context, 'now: ${info['now']}'));
    if (info['all'] is List) {
      tags.add(_tag(context, '成员数: ${(info['all'] as List).length}'));
    }

    if (def.isNotEmpty) {
      if (def['server'] != null) {
        tags.add(
          _tag(
            context,
            '地址: ${def['server']}${def['port'] != null ? ':${def['port']}' : ''}',
          ),
        );
      }

      final defFields = <String, dynamic>{
        for (final k in _defKeys)
          if (k != 'type' && def[k] != null) k: def[k],
      };
      tags.addAll(_scalarTags(context, defFields, const {}));
    }

    final history = info['history'];
    final extra = info['extra'];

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
                  child: Icon(Icons.circle, size: 10, color: dotColor),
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
                  Text(
                    delay == null ? '未测速' : (delay <= 0 ? '超时' : '$delay ms'),
                    style: TextStyle(
                      color: delayColor,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: tags),
            if (history is List && history.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                '历史延迟（共 ${history.length} 次，最近 5 次）',
                style: TextStyle(fontSize: 11, color: cs.secondary),
              ),
              const SizedBox(height: 4),
              _historyChips(context, history),
            ],
            if (extra is Map && extra.isNotEmpty)
              for (final e in extra.entries) ...[
                const SizedBox(height: 8),
                Text(
                  '${e.key}${e.value is Map ? '  (alive: ${(e.value as Map)['alive']})' : ''}',
                  style: TextStyle(
                    fontSize: 11,
                    color: cs.secondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (e.value is Map &&
                    (e.value as Map)['history'] is List &&
                    ((e.value as Map)['history'] as List).isNotEmpty) ...[
                  const SizedBox(height: 4),
                  _historyChips(context, (e.value as Map)['history'] as List),
                ],
              ],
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
