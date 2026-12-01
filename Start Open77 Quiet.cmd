@echo off
setlocal
cd /d "%~dp0" || exit /b 1
title OPEN//77 Server
echo Starting OPEN//77 Server...
powershell.exe -NoLogo -NoProfile -Command "& '.\Open77.Server.exe' 2>&1 | ForEach-Object { if ($_.ToString() -notmatch '(?:(?:(?i)\[(?:INF|DBG|TRC)\].*(?:\[npc[-_ ]authority\]|\[crowd\] (?:visit npc=|task npc=\S+ kind=(?:(?:traffic|workspot|remove|panic|dead|ignored)\b|calm reason=flee_timeout\b)))|(?i:\[INF\]\s+(?:NPC authority strike\b.*\breason=motion_jump\b|NPC motion accepted=\d+ refused(?:=\d+|\{[^}]*\})|Player \d+ executed \x27admin\.read\.[^\x27]+\x27 via open77_admin\b|NPC spawn projection adopted\b)|\[WRN\]\s+NPC motion rejected\b.*\breason=motion_jump\b))|\[INF\]\s+(?:\[resource:open77_traffic\]\s+\[open77_traffic\]\s+(?:spawned car \d+ on corridor\b|spawn deferrals in the last \d+ s:|quarantined corridor span-\d+-\d+ for \d+ s after \d+ close-range ground query failures \(no_ground\)\s*$)|\[resource:open77_vehicles\]\s+authority vehicle=\d+ owner=\d+ epoch=\d+ reason=none\s*$))') { $_.ToString() } }; exit $LASTEXITCODE"
set "SERVER_EXIT=%ERRORLEVEL%"
echo OPEN//77 Server exited with code %SERVER_EXIT%.
pause
exit /b %SERVER_EXIT%
