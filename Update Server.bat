@echo off
rem Double-click to send index.html and server.py to the dashboard server. Your tasks are not touched.
setlocal
set SERVER=YOUR_SERVER_IP
set KEYS=%USERPROFILE:\=/%/.ssh
cd /d "%~dp0"
"%SystemRoot%\System32\tar.exe" -czf - index.html server.py | "%SystemRoot%\System32\OpenSSH\ssh.exe" -T -i "%KEYS%/dashboard_update" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 -o HostKeyAlias=dashboard -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=%KEYS%/dashboard_known_hosts" root@%SERVER%
set RESULT=%ERRORLEVEL%
if not %RESULT%==0 echo The update did not go through. The message above says why.
if not "%~1"=="nopause" pause
exit /b %RESULT%
