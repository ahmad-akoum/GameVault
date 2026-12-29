import 'dart:convert';
import 'dart:io';
import 'package:gamevault/services/steam_scanner.dart';

Future<void> main() async {
  final result = await SteamScanner().scan([r'D:\SteamLibrary']);
  stdout.writeln(
    const JsonEncoder.withIndent('  ').convert({
      'paths': result.paths,
      'count': result.games.length,
      'warnings': result.warnings,
      'games': result.games
          .map((g) => {'id': g.appId, 'name': g.name, 'library': g.libraryPath})
          .toList(),
    }),
  );
}
