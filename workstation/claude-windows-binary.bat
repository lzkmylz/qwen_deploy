@echo off
REM Claude Code 启动脚本 (Windows, 二进制方式)
REM 使用前请修改 <4090-IP> 为你的 4090 服务器 IP

set "ANTHROPIC_API_KEY=sk-litellm-local"
set "ANTHROPIC_API_BASE=http://<4090-IP>:4000"

%~dp0claude-binary\claude.exe %*
