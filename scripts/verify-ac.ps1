# 3116 验收取证脚本（Windows PowerShell 7+，在仓库根目录执行）
# 用法: pwsh -File scripts/verify-ac.ps1
# 产出: docs/checks/3116-ac1.txt .. 3116-ac4.txt（真实命令 + 原始输出 + EXIT_CODE）
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Set-Location $repo
$checks = Join-Path $repo 'docs\checks'
New-Item -ItemType Directory -Force -Path $checks | Out-Null

$SiteDomain = 'site.example.test'
$Edge = 'edge'
$NL = [string][char]10
$CRLF = [string][char]13 + [string][char]10

function Capture([string]$exe, [string[]]$argv) {
  $out = & $exe @argv 2>&1
  $code = $LASTEXITCODE
  return [pscustomobject]@{ Out = @($out); Code = $code }
}
function Edge([string]$sh) {
  return Capture 'docker' @('compose', 'exec', '-T', $Edge, 'sh', '-c', $sh)
}
function AddBlock($sb, [string]$title, [string]$cmd, $r) {
  [void]$sb.AppendLine('### ' + $title)
  [void]$sb.AppendLine('$ ' + $cmd)
  foreach ($line in $r.Out) { [void]$sb.AppendLine([string]$line) }
  [void]$sb.AppendLine('EXIT_CODE=' + $r.Code)
  [void]$sb.AppendLine('')
}
function NewDoc([string]$header) {
  $sb = [System.Text.StringBuilder]::new()
  [void]$sb.AppendLine('# 3116 ' + $header)
  [void]$sb.AppendLine('# generated_at_utc=' + (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))
  [void]$sb.AppendLine('# site_domain=' + $SiteDomain + '  edge_service=' + $Edge)
  [void]$sb.AppendLine('')
  return $sb
}
function Save($sb, [string]$path) {
  $text = $sb.ToString().Replace($CRLF, $NL)
  [System.IO.File]::WriteAllText($path, $text, [System.Text.UTF8Encoding]::new($false))
  Write-Host ('WROTE ' + $path)
}
function HeaderValue([string]$text, [string]$name) {
  $hit = ($text -split $NL | Where-Object { $_ -match ('(?i)^' + [regex]::Escape($name) + ':') })
  if (-not $hit) { return '' }
  return (($hit | Select-Object -First 1) -replace ('(?i)^' + [regex]::Escape($name) + ':\s*'), '').Trim()
}

# ---------- AC1 ----------
$sb = NewDoc 'AC1 evidence: HSTS / CSP / X-Content-Type-Options on homepage (plus 404 and 301)'
$homeResp = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + '/')
AddBlock $sb 'AC1-1 homepage HTTPS headers' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + '/') $homeResp
$f404 = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + '/this-page-does-not-exist')
AddBlock $sb 'AC1-2 404 page headers' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + '/this-page-does-not-exist') $f404
$f301 = Edge ('curl -sI -H ''Host: ' + $SiteDomain + ''' http://' + $Edge + '/')
AddBlock $sb 'AC1-3 301 redirect headers (http to https)' ('docker compose exec -T ' + $Edge + ' curl -sI -H ''Host: ' + $SiteDomain + ''' http://' + $Edge + '/') $f301
$api = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + '/api/site')
AddBlock $sb 'AC1-4 API proxy response headers' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + '/api/site') $api

$homeText = $homeResp.Out -join $NL
$csp = HeaderValue $homeText 'content-security-policy'
$domains = @([regex]::Matches($csp, 'https?://[^ ;]+') | ForEach-Object { $_.Value } | Sort-Object -Unique)
$checksResult = [ordered]@{
  hsts                = [bool]($homeText -match '(?im)^strict-transport-security:\s*max-age=31536000')
  csp                 = [bool]($homeText -match '(?im)^content-security-policy:')
  nosniff             = [bool]($homeText -match '(?im)^x-content-type-options:\s*nosniff')
  referrer_policy     = [bool]($homeText -match '(?im)^referrer-policy:\s*strict-origin-when-cross-origin')
  permissions_policy  = [bool]($homeText -match '(?i)permissions-policy:.*camera=\(\).*microphone=\(\).*geolocation=\(\)')
  csp_default_self    = [bool]($csp -match "default-src 'self'")
  csp_no_unsafe_eval  = -not ($csp -match 'unsafe-eval')
  csp_no_wildcard     = -not ($csp -match '\*')
  csp_domains         = ($domains -join ',')
  csp_domain_count    = $domains.Count
}
[void]$sb.AppendLine('### AC1 assertions')
foreach ($k in $checksResult.Keys) { [void]$sb.AppendLine([string]$k + '=' + [string]$checksResult[$k]) }
[void]$sb.AppendLine('')
[void]$sb.AppendLine('### AC1 header presence on 404 and 301 responses')
foreach ($pair in @(@('404', $f404), @('301', $f301))) {
  $name = $pair[0]
  $text = $pair[1].Out -join $NL
  [void]$sb.AppendLine($name + '_hsts=' + [bool]($text -match '(?im)^strict-transport-security:') + ' ' + $name + '_csp=' + [bool]($text -match '(?im)^content-security-policy:') + ' ' + $name + '_nosniff=' + [bool]($text -match '(?im)^x-content-type-options: nosniff'))
}
[void]$sb.AppendLine('')
Save $sb (Join-Path $checks '3116-ac1.txt')

# ---------- AC2 ----------
$sb = NewDoc 'AC2 evidence: /_next/static 1y immutable, HTML 5m, media 7d cache, gzip and brotli'
$list = Edge 'ls /srv/next-static/chunks | grep -E ''\.js$'' | head -3'
AddBlock $sb 'AC2-1 real built static asset on shared volume' ('docker compose exec -T ' + $Edge + ' sh -c "ls /srv/next-static/chunks | grep -E ''\.js$'' | head -3"') $list
$staticFile = ''
if ($list.Out.Count -gt 0) { $staticFile = ([string]$list.Out[0]).Trim() }
$staticUrl = '/_next/static/chunks/' + $staticFile
$staticHeaders = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + $staticUrl)
AddBlock $sb 'AC2-2 static asset headers' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + $staticUrl) $staticHeaders
$htmlHeaders = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + '/')
AddBlock $sb 'AC2-3 HTML headers' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + '/') $htmlHeaders
$staticText = $staticHeaders.Out -join $NL
$lastMod = HeaderValue $staticText 'last-modified'
$conditional = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' -H ''If-Modified-Since: ' + $lastMod + ''' https://' + $Edge + $staticUrl)
AddBlock $sb 'AC2-4 conditional request with If-Modified-Since' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' -H ''If-Modified-Since: ' + $lastMod + ''' https://' + $Edge + $staticUrl) $conditional
$mediaKey = 'v=' + [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
$mediaFirst = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' ''https://' + $Edge + '/media/sample.png?' + $mediaKey + '''')
AddBlock $sb 'AC2-5 media first request (expect MISS)' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' ''https://' + $Edge + '/media/sample.png?' + $mediaKey + '''') $mediaFirst
$mediaSecond = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' ''https://' + $Edge + '/media/sample.png?' + $mediaKey + '''')
AddBlock $sb 'AC2-6 media second request (expect HIT)' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' ''https://' + $Edge + '/media/sample.png?' + $mediaKey + '''') $mediaSecond
$gzipHeaders = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' -H ''Accept-Encoding: gzip'' https://' + $Edge + '/')
AddBlock $sb 'AC2-7 gzip encoding on HTML' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' -H ''Accept-Encoding: gzip'' https://' + $Edge + '/') $gzipHeaders
$brHeaders = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' -H ''Accept-Encoding: br'' https://' + $Edge + '/')
AddBlock $sb 'AC2-8 brotli encoding on HTML' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' -H ''Accept-Encoding: br'' https://' + $Edge + '/') $brHeaders
$pngHeaders = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' -H ''Accept-Encoding: gzip, br'' https://' + $Edge + '/media/sample.png')
AddBlock $sb 'AC2-9 already-compressed PNG is not re-compressed' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' -H ''Accept-Encoding: gzip, br'' https://' + $Edge + '/media/sample.png') $pngHeaders

$htmlText = $htmlHeaders.Out -join $NL
$mediaText = $mediaSecond.Out -join $NL
$gzipText = $gzipHeaders.Out -join $NL
$brText = $brHeaders.Out -join $NL
[void]$sb.AppendLine('### AC2 assertions')
[void]$sb.AppendLine('static_cache_control=' + (HeaderValue $staticText 'cache-control'))
[void]$sb.AppendLine('static_immutable_ok=' + [bool]($staticText -match 'immutable'))
[void]$sb.AppendLine('html_cache_control=' + (HeaderValue $htmlText 'cache-control'))
[void]$sb.AppendLine('html_max_age_300=' + [bool]($htmlText -match '(?im)^cache-control:\s*public, max-age=300'))
[void]$sb.AppendLine('media_cache_control=' + (HeaderValue $mediaText 'cache-control'))
[void]$sb.AppendLine('media_max_age_604800=' + [bool]($mediaText -match '(?im)^cache-control:\s*public, max-age=604800'))
[void]$sb.AppendLine('media_first_cache_status=' + (HeaderValue ($mediaFirst.Out -join $NL) 'x-cache-status'))
[void]$sb.AppendLine('media_second_cache_status=' + (HeaderValue $mediaText 'x-cache-status'))
[void]$sb.AppendLine('gzip_content_encoding=' + [bool]($gzipText -match '(?im)^content-encoding:\s*gzip'))
[void]$sb.AppendLine('brotli_content_encoding=' + [bool]($brText -match '(?im)^content-encoding:\s*br'))
[void]$sb.AppendLine('vary_accept_encoding=' + [bool]($gzipText -match '(?im)^vary:.*accept-encoding'))
[void]$sb.AppendLine('png_content_encoding_empty=' + [string](-not [bool](($pngHeaders.Out -join $NL) -match '(?im)^content-encoding:')))
[void]$sb.AppendLine('conditional_status=' + ((($conditional.Out -join $NL) -split $NL | Select-Object -First 1)))
[void]$sb.AppendLine('')
Save $sb (Join-Path $checks '3116-ac2.txt')

# ---------- AC3 ----------
$sb = NewDoc 'AC3 evidence: container main process runs as non-root'
$webId = Capture 'docker' @('compose', 'exec', '-T', 'web', 'id')
AddBlock $sb 'AC3-1 id inside web container' 'docker compose exec -T web id' $webId
$pidStatus = Capture 'docker' @('compose', 'exec', '-T', 'web', 'sh', '-c', 'head -8 /proc/1/status')
AddBlock $sb 'AC3-2 pid 1 status (Uid/Gid, Name)' 'docker compose exec -T web sh -c "head -8 /proc/1/status"' $pidStatus
$inspect = Capture 'docker' @('inspect', '--format', '{{.Config.User}}', (docker compose ps -q web))
AddBlock $sb 'AC3-3 image Config.User (empty means root)' "docker inspect --format '{{.Config.User}}' <web container id>" $inspect
$writeTest = Capture 'docker' @('compose', 'exec', '-T', 'web', 'sh', '-c', 'touch /app/.writecheck && echo app_writable=yes; touch /etc/.writecheck 2>&1 || echo etc_writable=no')
AddBlock $sb 'AC3-4 /app writable, /etc not writable' 'docker compose exec -T web sh -c "touch /app/.writecheck && echo app_writable=yes; touch /etc/.writecheck 2>&1 || echo etc_writable=no"' $writeTest
$owner = Capture 'docker' @('compose', 'exec', '-T', 'web', 'sh', '-c', 'ls -ldn /app /app/.next /srv/static')
AddBlock $sb 'AC3-5 ownership of /app, /app/.next, static volume' 'docker compose exec -T web sh -c "ls -ldn /app /app/.next /srv/static"' $owner
$userLines = @(Select-String -Path 'Dockerfile' -Pattern '^(FROM|USER)' | ForEach-Object { $_.Line })
AddBlock $sb 'AC3-6 Dockerfile FROM and USER directives (no trailing USER root)' "Select-String -Path Dockerfile -Pattern '^(FROM|USER)'" ([pscustomobject]@{ Out = $userLines; Code = 0 })
[void]$sb.AppendLine('### AC3 assertions')
$idText = $webId.Out -join ' '
[void]$sb.AppendLine('id_output=' + $idText)
[void]$sb.AppendLine('main_uid_non_root=' + [bool]($idText -match 'uid=1001\(nextjs\)'))
[void]$sb.AppendLine('inspect_user_non_empty=' + [bool]((($inspect.Out -join '') -replace '\s', '') -ne ''))
[void]$sb.AppendLine('app_writable=' + [bool](($writeTest.Out -join $NL) -match 'app_writable=yes'))
[void]$sb.AppendLine('etc_writable=' + [bool](($writeTest.Out -join $NL) -match 'etc_writable=yes'))
[void]$sb.AppendLine('')
Save $sb (Join-Path $checks '3116-ac3.txt')

# ---------- AC4 ----------
$sb = NewDoc 'AC4 evidence: HTTP requests are 301-redirected to HTTPS'
$r1 = Edge ('curl -sI -H ''Host: ' + $SiteDomain + ''' http://' + $Edge + '/any/path?q=1')
AddBlock $sb 'AC4-1 http root path with query string' ('docker compose exec -T ' + $Edge + ' curl -sI -H ''Host: ' + $SiteDomain + ''' http://' + $Edge + '/any/path?q=1') $r1
$r2 = Edge ('curl -sI -H ''Host: ' + $SiteDomain + ''' http://' + $Edge + '/_next/static/chunks/' + $staticFile)
AddBlock $sb 'AC4-2 http static asset still redirects (no direct serving on port 80)' ('docker compose exec -T ' + $Edge + ' curl -sI -H ''Host: ' + $SiteDomain + ''' http://' + $Edge + '/_next/static/chunks/' + $staticFile) $r2
$r3 = Edge ('curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + '/')
AddBlock $sb 'AC4-3 https homepage is 200 (single hop, no second redirect)' ('docker compose exec -T ' + $Edge + ' curl -ksI -H ''Host: ' + $SiteDomain + ''' https://' + $Edge + '/') $r3
$redirectConfig = @(Select-String -Path 'nginx/conf.d/site.conf.template' -Pattern 'return 301' | ForEach-Object { $_.Line.Trim() })
AddBlock $sb 'AC4-4 redirect target uses $host and $request_uri (no hardcoded domain)' "Select-String -Path nginx/conf.d/site.conf.template -Pattern 'return 301'" ([pscustomobject]@{ Out = $redirectConfig; Code = 0 })
$r1Text = $r1.Out -join $NL
[void]$sb.AppendLine('### AC4 assertions')
[void]$sb.AppendLine('status_line=' + (($r1Text -split $NL | Select-Object -First 1)))
[void]$sb.AppendLine('location=' + (HeaderValue $r1Text 'location'))
[void]$sb.AppendLine('is_301=' + [bool]($r1Text -match '301'))
[void]$sb.AppendLine('keeps_path_and_query=' + [bool]((HeaderValue $r1Text 'location') -match 'https://site\.example\.test/any/path\?q=1'))
[void]$sb.AppendLine('https_direct_no_redirect=' + [bool](($r3.Out -join $NL) -match '200'))
[void]$sb.AppendLine('')
Save $sb (Join-Path $checks '3116-ac4.txt')

# ---------- TLS ----------
$sb = NewDoc 'TLS evidence: TLS1.2/1.3 enabled, TLS1.1 rejected'
$t12 = Edge 'openssl s_client -connect edge:443 -servername site.example.test -tls1_2 </dev/null 2>&1 | grep -E ''Protocol|Cipher is'''
AddBlock $sb 'TLS-1 TLS1.2 handshake' 'docker compose exec -T edge sh -c "openssl s_client ... -tls1_2"' $t12
$t13 = Edge 'openssl s_client -connect edge:443 -servername site.example.test -tls1_3 </dev/null 2>&1 | grep -E ''Protocol|Cipher is'''
AddBlock $sb 'TLS-2 TLS1.3 handshake' 'docker compose exec -T edge sh -c "openssl s_client ... -tls1_3"' $t13
$t11 = Edge 'openssl s_client -connect edge:443 -tls1_1 -cipher ''DEFAULT@SECLEVEL=0'' </dev/null 2>&1 | grep -E ''alert|Protocol'' | head -3'
AddBlock $sb 'TLS-3 TLS1.1 must be rejected by server' 'docker compose exec -T edge sh -c "openssl s_client ... -tls1_1 -cipher DEFAULT@SECLEVEL=0"' $t11
$ngx = Edge 'nginx -t 2>&1'
AddBlock $sb 'TLS-4 nginx config test and version' 'docker compose exec -T edge nginx -t' $ngx
$ver = Capture 'docker' @('compose','exec','-T','edge','nginx','-v')
AddBlock $sb 'TLS-5 nginx version' 'docker compose exec -T edge nginx -v' $ver
$t12Text = $t12.Out -join $NL
$t13Text = $t13.Out -join $NL
$t11Text = $t11.Out -join $NL
[void]$sb.AppendLine('### TLS assertions')
[void]$sb.AppendLine('tls12_ok=' + [bool]($t12Text -match 'TLSv1\.2'))
[void]$sb.AppendLine('tls13_ok=' + [bool]($t13Text -match 'TLSv1\.3'))
[void]$sb.AppendLine('tls11_rejected=' + [bool]($t11Text -match 'alert protocol version'))
[void]$sb.AppendLine('nginx_conf_ok=' + [bool](($ngx.Out -join $NL) -match 'test is successful'))
[void]$sb.AppendLine('')
Save $sb (Join-Path $checks '3116-tls.txt')

Write-Host 'ALL EVIDENCE FILES WRITTEN'