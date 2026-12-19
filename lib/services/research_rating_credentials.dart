import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;

/// Optional bridge to the owner-provisioned Windows current-user store.
/// The script contains file names only; secrets travel through a private pipe.
Future<Map<String, String>> loadResearchRatingCredentials({
  required bool research,
}) async {
  if (!Platform.isWindows) return {};
  final systemRoot = Platform.environment['SystemRoot'];
  if (systemRoot == null) return {};
  if (Platform.environment['LOCALAPPDATA']?.isNotEmpty != true) return {};
  final publicKey = File(
    p.join(
      Platform.environment['LOCALAPPDATA'] ?? '',
      'GameVault',
      'credentials',
      'itad-key.dpapi',
    ),
  );
  if (!research && !await publicKey.exists()) return {};
  const template = r"""
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
$values = @{}
$directory = Join-Path $env:LOCALAPPDATA '@folder\credentials'
foreach ($name in @keys) {
  try {
    $file = Join-Path $directory ($name + '.dpapi')
    if ((Get-Item -LiteralPath $file).Length -gt 4096) { continue }
    $secure = Get-Content -LiteralPath $file -Raw | ConvertTo-SecureString
    $value = [Net.NetworkCredential]::new('', $secure).Password
    if ($value -cmatch '^[A-Za-z0-9_-]{10,128}$') { $values[$name] = $value }
  } catch { }
}
[Console]::WriteLine((ConvertTo-Json -InputObject $values -Compress))
""";
  final script = template
      .replaceFirst('@folder', research ? 'GameVaultResearch' : 'GameVault')
      .replaceFirst(
        '@keys',
        research
            ? "'itad-key','rawg-key','igdb-client-id','igdb-client-secret'"
            : "'itad-key'",
      );
  try {
    // PowerShell expects UTF-16LE here. This keeps quotes and line breaks
    // intact across Dart's Windows process argument handling.
    final encoded = base64Encode([
      for (final unit in script.codeUnits) ...[unit & 0xff, unit >> 8],
    ]);
    final result = await Process.run(
      '$systemRoot\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
      ['-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand', encoded],
    ).timeout(const Duration(seconds: 8));
    if (result.exitCode != 0) return {};
    final keys = Map<String, String>.from(
      jsonDecode(result.stdout as String) as Map,
    );
    if (!research) keys.removeWhere((key, _) => key != 'itad-key');
    return keys;
  } catch (_) {
    return {};
  }
}
