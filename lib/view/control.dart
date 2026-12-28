import 'package:clashroot/service/control.dart';
import 'package:clashroot/widget.dart';
import 'package:flutter/material.dart';

class ControlView extends StatefulWidget {
  const ControlView({super.key});

  @override
  State<ControlView> createState() => _ControlViewState();
}

class _ControlViewState extends State<ControlView>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => false;

  String _scriptTag = 'boot-completed.sh check';
  String _scriptOutput = '--';
  ClashProcessInfo? _proc;
  String _rawCheck = '';
  bool _logsLoaded = false;
  String _logs = '';

  @override
  void initState() {
    super.initState();
    _runCheck();
  }

  Future<void> _runCheck() async {
    try {
      final r = await clashCheck();
      if (!mounted) return;
      setState(() {
        _proc = ClashProcessInfo.parse(r);
        _rawCheck = r;
        if (_scriptTag == 'boot-completed.sh check') _scriptOutput = r;
      });
    } catch (e) {
      showSnackBarGlobal('error', '$e');
    }
  }

  Future<void> _runScript(String action) async {
    final close = showSnackBarGlobal('load', '请稍候...');
    try {
      final result =
          action == 'test'
              ? await clashTest()
              : action == 'start'
              ? await clashStart()
              : await clashKill();
      close();
      if (!mounted) return;
      setState(() {
        _scriptTag = 'boot-completed.sh $action';
        _scriptOutput = result;
      });
      await _runCheck();
      showSnackBarGlobal(
        'success',
        action == 'test' ? '测试完成' : (action == 'start' ? '启动完成' : '已停止'),
      );
    } catch (e) {
      close();
      if (mounted) {
        setState(() {
          _scriptTag = 'boot-completed.sh $action';
          _scriptOutput = '$e';
        });
      }
      showSnackBarGlobal('error', '$e');
    }
  }

  Future<void> _loadLogs() async {
    try {
      final l = await readLogTail(300);
      if (!mounted) return;
      setState(() {
        _logs = l;
        _logsLoaded = true;
      });
    } catch (e) {
      showSnackBarGlobal('error', '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final p = _proc;
    final running = p?.running ?? false;

    return Scaffold(
      appBar: AppBar(
        title: const Text('控制'),
        actions: [
          IconButton(
            tooltip: '刷新进程状态',
            icon: const Icon(Icons.refresh),
            onPressed: _runCheck,
          ),
          themeToggleButton(context),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: () => _runScript('start'),
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('重启核心'),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.error,
                      foregroundColor: cs.onError,
                    ),
                    onPressed: () => _runScript('kill'),
                    icon: const Icon(Icons.stop),
                    label: const Text('停止核心'),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: FilledButton.tonalIcon(
                    onPressed: () => _runScript('test'),
                    icon: const Icon(Icons.fact_check),
                    label: const Text('测试配置'),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: openClashWebUi,
                    icon: const Icon(Icons.language),
                    label: const Text('WebUI'),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // 最近一次脚本输出
          Card.outlined(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '脚本执行返回',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            _scriptTag,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxHeight: 170),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        _scriptOutput,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // 解析后的进程指标
          Card.outlined(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '内核进程状态',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      _statusTag(
                        running ? '运行中' : '已停止',
                        running ? cs.primary : cs.error,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (p != null && running) ...[
                    Row(
                      children: [
                        _kv('PID / PPID', '${p.pid} / ${p.ppid}'),
                        _kv('CPU / MEM', '${p.cpu}% / ${p.mem}%'),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        _kv('VmRSS（常驻内存）', p.rss),
                        _kv('VmSize（虚拟内存）', p.vmSize),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        _kv('VmHWM（内存峰值）', p.vmHwm),
                        _kv('State', p.state),
                      ],
                    ),
                  ] else
                    Text(
                      '核心未运行（pidof clash 无进程），点击上方「重启核心」启动。',
                      style: TextStyle(
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // 原始 check 输出
          Card.outlined(
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            child: Theme(
              data: Theme.of(
                context,
              ).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                title: const Text(
                  '原始 check 输出（ps + /proc/pid/status）',
                  style: TextStyle(fontSize: 14),
                ),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                    child: _monoBox(_rawCheck.isEmpty ? '--' : _rawCheck, 300),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // 日志预览与导出
          Card.outlined(
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            child: Theme(
              data: Theme.of(
                context,
              ).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                onExpansionChanged: (open) {
                  if (open && !_logsLoaded) _loadLogs();
                },
                title: const Text(
                  '内核日志（clash.log 最后 300 行）',
                  style: TextStyle(fontSize: 14),
                ),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                    child: Column(
                      children: [
                        _monoBox(_logsLoaded ? _logs : '正在读取日志…', 320),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            IconButton(
                              tooltip: '重新读取日志',
                              icon: const Icon(Icons.refresh),
                              onPressed: _loadLogs,
                            ),
                            FilledButton.tonalIcon(
                              onPressed: exportClashLog,
                              icon: const Icon(Icons.download, size: 19),
                              label: const Text('导出最近 300 行'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusTag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _kv(String label, String value) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _monoBox(String text, double maxHeight) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      constraints: BoxConstraints(maxHeight: maxHeight),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(8),
      ),
      child: SingleChildScrollView(
        child: SelectableText(
          text,
          style: const TextStyle(
            fontFamily: 'monospace',
            fontSize: 11.5,
            height: 1.5,
          ),
        ),
      ),
    );
  }
}
