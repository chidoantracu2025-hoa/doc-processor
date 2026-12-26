@echo off
cd /d "%~dp0"
where py >nul 2>nul && (set PY=py) || (set PY=python)
%PY% --version >nul 2>nul || (echo May chua co Python. Cai tu python.org roi chay lai. & pause & exit /b 1)
start "" http://127.0.0.1:8000/ai-doc-processor-v1.2.0.html
%PY% -m http.server 8000 --bind 127.0.0.1
