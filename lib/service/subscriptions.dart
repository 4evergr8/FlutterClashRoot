import 'dart:convert';

import 'package:clashroot/service/control.dart';
import 'package:clashroot/service/path.dart';
import 'package:clashroot/service/yaml.dart';
import 'package:clashroot/widget.dart';
import 'package:crypto/crypto.dart';

String sha256Prefix(String input) {
  // 1. 转成字节
  final bytes = utf8.encode(input);

  // 2. 计算 SHA256
  final digest = sha256.convert(bytes);

  // 3. 转成十六进制字符串
  final hex = digest.toString();

  // 4. 返回前 length 个字符
  return hex.substring(0, 8);
}

String canonicalUrl(String input) {
  var uri = Uri.parse(input.trim());

  // 1. 统一 scheme + host 小写
  final scheme = uri.scheme.toLowerCase();
  final host = uri.host.toLowerCase();

  // 2. path 统一：空 → /
  String path = uri.path.isEmpty ? '/' : uri.path;

  // 3. 去掉末尾多余 /
  if (path.length > 1 && path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }

  // 4. query 不变（保留原语义）
  final query = uri.query;

  return Uri(
    scheme: scheme,
    userInfo: uri.userInfo.isNotEmpty ? uri.userInfo : null,
    host: host,
    port: uri.hasPort ? uri.port : null,
    path: path,
    query: query.isEmpty ? null : query,
  ).toString();
}

String formatTimeAgo(int pastMs) {
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  int seconds = (nowMs - pastMs) ~/ 1000;

  if (seconds <= 0) return '刚刚';

  const int secsPerMin = 60;
  const int secsPerHour = secsPerMin * 60;
  const int secsPerDay = secsPerHour * 24;
  const int secsPerMonth = secsPerDay * 30;
  const int secsPerYear = secsPerDay * 365;

  final years = seconds ~/ secsPerYear;
  seconds %= secsPerYear;
  final months = seconds ~/ secsPerMonth;
  seconds %= secsPerMonth;
  final days = seconds ~/ secsPerDay;
  seconds %= secsPerDay;
  final hours = seconds ~/ secsPerHour;
  seconds %= secsPerHour;
  final minutes = seconds ~/ secsPerMin;

  final List<String> parts = [];
  if (years > 0) parts.add('$years年');
  if (months > 0) parts.add('$months个月');
  if (days > 0) parts.add('$days天');
  if (hours > 0) parts.add('$hours小时');
  if (minutes > 0) parts.add('$minutes分');

  if (parts.isEmpty) return '刚刚';
  return '${parts.join()}前';
}

String formatSize(int bytes) {
  const mb = 1024 * 1024;
  const gb = mb * 1024;
  const tb = gb * 1024;

  final valueMB = bytes / mb;

  if (valueMB < 1024) {
    return '${valueMB.toStringAsFixed(1)}M';
  }

  final valueGB = bytes / gb;
  if (valueGB < 1024) {
    return '${valueGB.toStringAsFixed(1)}G';
  }

  final valueTB = bytes / tb;
  return '${valueTB.toStringAsFixed(1)}T';
}

Future<Map<String, dynamic>> subscriptionsLoad([Map<String, dynamic>? input]) async {
  final Map<String, dynamic> result = input ?? await yamlRead(dataPath);

  final raw = (result['subscriptions'] as List?) ?? [];

  final list = raw.map((e) => Map<String, dynamic>.from(e)).toList();

  list.sort((a, b) {
    final aFav = a['favorite'] == true ? 0 : 1;
    final bFav = b['favorite'] == true ? 0 : 1;

    if (aFav != bFav) return aFav - bFav;

    return (a['label'] ?? '').toString().compareTo((b['label'] ?? '').toString());
  });

  result['subscriptions'] = list;
  return result;
}

Future<void> subscriptionsSwitch(String id) async {
  final data = await yamlRead(dataPath);

  final config = await yamlRead(configPath);

  final secret = data['secret'];

  if (secret != null && secret.toString().isNotEmpty) {
    config['secret'] = secret;
  }

  final providers = Map<String, dynamic>.from(config['proxy-providers'] ?? {});

  final template = providers['provider'];
  if (template == null) {
    throw Exception('config.yaml 中没有 provider');
  }

  final list = (data['subscriptions'] as List).map((e) => Map<String, dynamic>.from(e)).toList();
  final selected = list.firstWhere((e) => e['id'] == id);
  final others = list.where((e) => e['id'] != id).toList();

  Map<String, dynamic> build(Map<String, dynamic> sub) => {
    ...Map<String, dynamic>.from(template as Map),
    'url': sub['link'],
    'path': './config/${sub['id']}.yaml',
  };

  config['proxy-providers'] = <String, dynamic>{
    'provider': build(selected),
    for (var i = 0; i < others.length; i++) 'provider${i + 1}': build(others[i]),
  };

  // 分流配置以 data.yaml 顶层的 exclude-package / include-package 为准，每次切换订阅都同步写入 config.yaml
  final tun = Map<String, dynamic>.from(config['tun'] ?? {});
  tun.remove('include-package');
  tun.remove('exclude-package');

  final exclude = data['exclude-package'];
  final include = data['include-package'];

  if (exclude != null) {
    tun['exclude-package'] = exclude;
  } else if (include != null) {
    tun['include-package'] = include;
  }

  config['tun'] = tun;

  await yamlWrite(config, configPath);
  await clashStart();
}

Future<Map<String, dynamic>> subscriptionsRefresh(Map<String, dynamic> data) async {
  final ua = data['ua'];
  final timeout = data['timeout'];

  final List<Map<String, dynamic>> input =
      (data['subscriptions'] as List).map((e) => Map<String, dynamic>.from(e)).toList();

  final Map<String, Map<String, dynamic>> resultMap = {for (var s in input) s['id']: Map<String, dynamic>.from(s)};

  final futures =
      input.map((sub) async {
        final id = sub['id'];
        try {
          final downloadResult = await yamlDownload(sub['link'], ua, id, timeout);
          return {'id': id, 'data': downloadResult};
        } catch (e) {
          showSnackBarGlobal("error", '${sub['label'] ?? id} 失败: $e');
          return null;
        }
      }).toList();

  final results = await Future.wait(futures);

  for (var r in results) {
    if (r == null) continue;

    final id = r['id'];
    final downloadResult = r['data'] as Map<String, dynamic>?;

    if (downloadResult == null) continue;

    final old = resultMap[id] ?? {};

    resultMap[id] = {
      ...old,
      'expire': downloadResult['expire'] ?? old['expire'],
      'upload': downloadResult['upload'] ?? old['upload'],
      'download': downloadResult['download'] ?? old['download'],
      'total': downloadResult['total'] ?? old['total'],
    };
  }

  return {...data, 'subscriptions': resultMap.values.toList()};
}

Future<Map<String, dynamic>> subscriptionsAdd(Map<String, dynamic> data, String input) async {
  final ua = data['ua'];
  final timeout = data['timeout'];
  final list = data['subscriptions'];
  final existingLinks = list.map((e) => e['link']).whereType<String>().toSet();

  final seen = <String>{};
  final links = <String>[];

  for (final raw in input.split('\n')) {
    final text = raw.trim();

    // 空行在这里就丢掉，不能指望 canonicalUrl 之后再过滤：
    // 空串经规范化会变成 "///"，非空，拦不住
    if (text.isEmpty) continue;

    final link = canonicalUrl(text);

    if (existingLinks.contains(link)) continue;
    if (!seen.add(link)) continue;

    links.add(link);
  }

  final futures =
      links.map((link) async {
        try {
          return await yamlDownload(link, ua, sha256Prefix(link), timeout);
        } catch (e) {
          showSnackBarGlobal("error", '$link 添加失败: $e');
          return null;
        }
      }).toList();

  final results = await Future.wait(futures);

  for (var r in results) {
    if (r != null) {
      r['new'] = true;
      list.add(r);
    }
  }
  return data;
}
