param(
	[string]$GodotExecutable = "godot",
	[string]$ProjectRoot = (Split-Path -Parent $PSScriptRoot),
	[ValidateRange(1, 7200)]
	[int]$TimeoutSeconds = 1800,
	[ValidatePattern('^[0-9a-f]{64}$')]
	[string]$Approve
)

$ErrorActionPreference = "Stop"
$scriptArguments = @()
if ($Approve) {
	$scriptArguments += "--approve=$($Approve.ToLowerInvariant())"
}
& "$PSScriptRoot\invoke_godot_project_tool.ps1" `
	-ScriptPath "res://tools/import_asset_sources.gd" `
	-GodotExecutable $GodotExecutable `
	-ProjectRoot $ProjectRoot `
	-ExpectedOutputPattern 'Asset source import:' `
	-ScriptArguments $scriptArguments `
	-TimeoutSeconds $TimeoutSeconds

$reportPath = Join-Path $ProjectRoot "build\asset_library\source_import_report.json"
if (-not (Test-Path -LiteralPath $reportPath)) {
	throw "Asset import report was not created: $reportPath"
}
$report = Get-Content -LiteralPath $reportPath -Raw -Encoding UTF8 | ConvertFrom-Json
if (-not $report.ok -or -not $report.plan_sha256) {
	throw "Asset import report is unhealthy: $reportPath"
}
if ($Approve) {
	if ($report.mode -ne "apply" -or $report.plan_sha256 -ne $Approve -or $report.applied_count -ne @($report.changes).Count) {
		throw "Asset import did not apply the approved plan."
	}
} else {
	if ($report.mode -ne "preview" -or $report.applied_count -ne 0) {
		throw "Expected a read-only preview."
	}
	$report.changes | Select-Object -First 20 action, kind, path | Format-Table -AutoSize
	Write-Host "Preview only. Review $reportPath"
	Write-Host "Apply with -Approve $($report.plan_sha256)"
}
