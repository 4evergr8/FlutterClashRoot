import 'dart:io';

import 'package:clashroot/service/path.dart';
import 'package:quick_settings_with_flutter_plugins/quick_settings.dart';

Future<String> clashKill() async {
  final result = await Process.run("su", ["-c", "busybox", "sh", scriptPath, "kill"]);

  final code = result.exitCode;
  final output = result.stdout.toString();
  final error = result.stderr.toString();

  if (code != 0) {
    throw Exception("FAIL\n$output\n$error");
  }
  await QuickSettings.syncTile(
    Tile(
      label: "ClashRoot",
      tileStatus: TileStatus.inactive,
      drawableName: 'alarm_off',
      contentDescription: "Clash核心已停止",
    ),
  );
  return "OK\n$output";
}

Future<String> clashStart() async {
  final result = await Process.run("su", ["-c", "busybox", "sh", scriptPath, "start"]);

  final code = result.exitCode;
  final output = result.stdout.toString();
  final error = result.stderr.toString();

  if (code != 0) {
    throw Exception("FAIL\n$output\n$error");
  }
  await QuickSettings.syncTile(
    Tile(
      label: "ClashRoot",
      tileStatus: TileStatus.active,
      drawableName: 'alarm_on',
      contentDescription: "Clash核心已启动",
    ),
  );
  return "OK\n$output";
}

Future<String> exportLog(int lines) async {
  final now = DateTime.now();
  final stamp = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
  final target = '/sdcard/Download/clash-log-$stamp.txt';

  final result = await Process.run("su", ["-c", "busybox tail -n $lines $logPath > '$target' && chmod 644 '$target'"]);

  if (result.exitCode != 0) {
    throw Exception("FAIL\n${result.stdout}\n${result.stderr}");
  }
  return target;
}

Future<String> clashTest() async {
  final result = await Process.run("su", ["-c", "busybox", "sh", scriptPath, "test"]);

  final code = result.exitCode;
  final output = result.stdout.toString();
  final error = result.stderr.toString();

  return "code=$code\n$output\n$error".trim();
}

Future<String> clashCheck() async {
  final result = await Process.run("su", ["-c", "busybox", "sh", scriptPath, "check"]);

  final code = result.exitCode;
  final output = result.stdout.toString();
  final error = result.stderr.toString();

  return "code=$code\n$output\n$error".trim();
}
