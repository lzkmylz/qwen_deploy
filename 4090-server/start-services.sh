#!/bin/bash
# 在 4090 服务器上运行此脚本启动服务

echo "加载 Docker 镜像..."
gunzip -c llama-cpp.tar.gz | docker load
gunzip -c litellm.tar.gz | docker load

echo "启动服务..."
docker-compose up -d

echo "服务状态:"
docker-compose ps

echo ""
echo "查看日志 (按 Ctrl+C 退出):"
docker-compose logs -f
