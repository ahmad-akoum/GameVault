import 'dart:convert';
import 'dart:io';

/// Optional bridge to the owner-provisioned Windows current-user store.
/// The script contains file names only; secrets travel through a private pipe.
Future<Map<String, String>> loadResearchRatingCredentials({
  required bool research,
}) async {
  // Public builds must not read credentials left by an older installation.
  if (!research || !Platform.isWindows) return {};
  final systemRoot = Platform.environment['SystemRoot'];
  if (systemRoot == null) return {};
  if (Platform.environment['LOCALAPPDATA']?.isNotEmpty != true) return {};
  const template = r"""
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$env:PSModulePath = [IO.Path]::Combine($PSHOME, 'Modules')
$values = @{}
$directory = Join-Path $env:LOCALAPPDATA 'GameVaultResearch\credentials'
foreach ($name in 'itad-key','rawg-key','igdb-client-id','igdb-client-secret') {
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
  try {
    // PowerShell expects UTF-16LE here. This keeps quotes and line breaks
    // intact across Dart's Windows process argument handling.
    final encoded = base64Encode([
      for (final unit in template.codeUnits) ...[unit & 0xff, unit >> 8],
    ]);
    final result = await Process.run(
      '$systemRoot\\System32\\WindowsPowerShell\\v1.0\\powershell.exe',
      ['-NoLogo', '-NoProfile', '-NonInteractive', '-EncodedCommand', encoded],
    ).timeout(const Duration(seconds: 8));
    if (result.exitCode != 0) return {};
    return Map<String, String>.from(jsonDecode(result.stdout as String) as Map);
  } catch (_) {
    return {};
  }
}
