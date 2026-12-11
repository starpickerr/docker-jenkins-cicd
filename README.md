# Docker + Jenkins：访问计数网站与自动部署

我们要做一个**打开或刷新首页就会增加一次全站访问计数的网站**，再用它演示从 GitHub 提交代码到 Jenkins 自动测试、构建镜像和部署的完整流程。网站功能刻意保持简单，重点是验证：**新版本能自动上线，测试不通过就不部署，部署失败能回滚，访问计数不会因更新或回滚而丢失。**

## 网站怎么运行

- **Flask 提供网页。** 访问首页 `GET /` 时，服务将 Redis 中的累计计数加一，并把新数字显示在页面上。所有访问者共用这个数字，不按账号或 IP 去重。
- **Redis 保存计数。** Docker Compose 一键启动 Flask 和 Redis，应用通过 `REDIS_URL` 连接 Redis。Redis 的数据保存在具名卷中；保留数据卷、重建容器后，计数从原值继续。
- **健康检查不算访问。** `GET /healthz` 检查应用是否能访问 Redis，但不增加计数。Redis 不可用时返回 HTTP 503，供部署流程判断新版本是否可用。

## 代码怎么变成上线版本

1. **触发测试。** 代码推送到 GitHub 后，Jenkins 检出本次提交并运行 pytest。测试失败就停止，不构建镜像，也不修改演示环境。
2. **构建镜像。** 测试通过后构建 Docker 镜像，用本次 Git 提交的 SHA 标记，便于知道当前运行的是哪次提交。
3. **部署和检查。** 只有 `main` 分支的成功构建会部署到演示环境。部署脚本让 Docker Compose 使用新镜像，并检查 `/healthz`；通过后才记录为成功版本。
4. **失败则回滚。** 如果新版本启动失败，或启动后健康检查不通过，部署脚本恢复上一个通过检查的应用镜像并重新检查。这个过程不删除 Redis 数据卷。

## 做到什么算完成

- **正常上线：** 修改首页文案并推送到 `main`，Jenkins 自动完成测试、构建、部署；浏览器能看到新文案，运行镜像与提交 SHA 对得上。
- **测试拦截：** 提交一个会让测试失败的改动，Jenkins 在测试阶段停止，演示环境仍运行上一版本。
- **回滚和持久化：** 让候选版本的健康检查失败，验证服务能恢复到上一版本；保留数据卷重建容器后，再打开首页，计数继续累加。
- **从头复现：** 从干净的仓库检出开始，按说明启动应用、运行测试，并验证流水线。

## 本地运行与测试

应用源码、依赖清单和测试已就绪。安装运行依赖后启动：

```bash
pip install -r requirements.txt
python -m app                 # 监听 0.0.0.0:5000；也可用 flask --app app run
```

首页 `GET /` 需要可连接的 Redis 才会计数，连接地址由 `REDIS_URL` 指定（默认 `redis://localhost:6379/0`）。运行测试：

```bash
pip install -r requirements-dev.txt
pytest                        # 测试使用 fakeredis，无需真实 Redis
```

## 使用 Docker Compose

安装 Docker Engine（或 Docker Desktop）和 Docker Compose 后，在仓库根目录运行：

```bash
docker compose up -d --build
```

在运行 Docker 的机器上打开 [http://localhost:5000](http://localhost:5000)。如端口被占用，可在启动命令前加 `APP_PORT=5001`，再访问 5001 端口。Redis 只在 Compose 网络内可达。

停止并重建容器时，使用 `docker compose down` 后再启动。不要给 `down` 加 `-v`：该选项会删除保存计数的 Redis 数据卷。Redis 已启用 AOF，并将数据写入具名卷。

### 交接给 Jenkins

应用镜像在仓库根目录构建；Jenkins 构建和演示部署使用同一台 Docker 主机时，可以把按提交 SHA 标记的本地镜像直接交给 Compose：

```bash
image="visit-counter:$(git rev-parse HEAD)"
docker build -t "$image" .
APP_IMAGE="$image" docker compose up -d --no-build
```

`APP_IMAGE` 是完整的应用镜像引用，`--no-build` 确保部署使用已构建的镜像。应用的 Compose 健康检查使用 `/healthz`；部署时保持 Compose 项目名不变，以继续使用原有 Redis 数据卷。

Jenkins 持续集成的启动和验收步骤见 [Jenkins 使用说明](./jenkins/README.md)。自动部署与回滚的交接安排见[开发计划](./开发计划.md)。
