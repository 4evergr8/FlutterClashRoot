import 'package:clashroot/service/path.dart';
import 'package:clashroot/service/yaml.dart';
import 'package:flutter/material.dart';

/// 只读预览订阅配置中的 proxies 节点列表
class ProxyPreviewView extends StatefulWidget {
  final Map<String, dynamic> sub;

  const ProxyPreviewView({super.key, required this.sub});

  @override
  State<ProxyPreviewView> createState() => _ProxyPreviewViewState();
}

class _ProxyPreviewViewState extends State<ProxyPreviewView> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _proxies = [];
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final config = await yamlRead('$mainPath/config/${widget.sub['id']}.yaml');
      final raw = config['proxies'];
      final list =
          raw is List
              ? raw
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList()
              : <Map<String, dynamic>>[];
      if (!mounted) return;
      setState(() {
        _proxies = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  String _formatValue(dynamic v) {
    if (v is Map) {
      return v.entries.map((e) => '${e.key}: ${_formatValue(e.value)}').join('，');
    }
    if (v is List) {
      return v.map(_formatValue).join('，');
    }
    return '$v';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = _query.trim().toLowerCase();
    final filtered =
        q.isEmpty
            ? _proxies
            : _proxies.where((p) {
              return '${p['name']} ${p['type']} ${p['server']}'
                  .toLowerCase()
                  .contains(q);
            }).toList();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.sub['label']}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              'proxies 节点预览（只读）',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: '重新加载',
            icon: const Icon(Icons.refresh),
            onPressed: _loading ? null : _load,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body:
          _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
              ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.error_outline, size: 40, color: cs.error),
                      const SizedBox(height: 12),
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh),
                        label: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              )
              : Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Column(
                      children: [
                        SearchBar(
                          hintText: '搜索节点名称、服务器或协议',
                          leading: const Icon(Icons.search),
                          onChanged: (v) => setState(() => _query = v),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '共 ${_proxies.length} 个节点',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                              if (q.isNotEmpty)
                                Text(
                                  '匹配 ${filtered.length} 个',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: cs.primary,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child:
                        filtered.isEmpty
                            ? Center(
                              child: Text(
                                _proxies.isEmpty
                                    ? '该订阅配置中没有 proxies 字段或列表为空'
                                    : '没有匹配的节点',
                                style: TextStyle(color: cs.onSurfaceVariant),
                              ),
                            )
                            : ListView.builder(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                              itemCount: filtered.length,
                              itemBuilder:
                                  (context, i) => _buildProxyCard(filtered[i]),
                            ),
                  ),
                ],
              ),
    );
  }

  Widget _buildProxyCard(Map<String, dynamic> p) {
    final cs = Theme.of(context).colorScheme;
    final type = '${p['type'] ?? ''}'.toUpperCase();
    final server = '${p['server'] ?? ''}';
    final port = '${p['port'] ?? ''}';

    final tags = <String>[
      if (p['network'] != null && '${p['network']}'.isNotEmpty) '${p['network']}',
      if (p['tls'] == true) 'TLS',
      if (p['udp'] == true) 'UDP',
      if (p['cipher'] != null) '${p['cipher']}',
    ];

    final extra =
        Map<String, dynamic>.from(p)..removeWhere(
          (k, _) => const {
            'name',
            'type',
            'server',
            'port',
            'network',
            'tls',
            'udp',
            'cipher',
          }.contains(k),
        );

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  margin: const EdgeInsets.only(top: 2, right: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    type.isEmpty ? 'PROXY' : type,
                    style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: cs.onPrimaryContainer,
                      height: 1.2,
                    ),
                  ),
                ),
                Expanded(
                  child: SelectableText(
                    '${p['name'] ?? '(未命名)'}',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ],
            ),
            if (server.isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.dns_outlined, size: 15, color: cs.onSurfaceVariant),
                  const SizedBox(width: 5),
                  Expanded(
                    child: SelectableText(
                      port.isEmpty ? server : '$server:$port',
                      style: TextStyle(fontSize: 13, color: cs.onSurface),
                    ),
                  ),
                ],
              ),
            ],
            if (tags.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [for (final t in tags) _tag(t, cs)],
              ),
            ],
            if (extra.isNotEmpty)
              Theme(
                data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: const EdgeInsets.only(bottom: 4),
                  visualDensity: VisualDensity.compact,
                  iconColor: cs.onSurfaceVariant,
                  collapsedIconColor: cs.onSurfaceVariant,
                  title: Text(
                    '更多参数（${extra.length}）',
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  children: [
                    for (final e in extra.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 3),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 110,
                              child: Text(
                                e.key,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: SelectableText(
                                _formatValue(e.value),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurface,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tag(String text, ColorScheme cs) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant, height: 1.3),
      ),
    );
  }
}
