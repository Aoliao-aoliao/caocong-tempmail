# 发布与部署

应用的唯一维护源是本仓库。`package.json` 表示安装版本；GitHub 正式 Release 表示对外稳定版本，文档工作流自动生成公开公告。更新提示不传送业务数据。

`Deploy owner website` 只部署作者已有站点。GitHub `production` 环境保存 DEPLOY_HOST、DEPLOY_PORT、DEPLOY_USER、DEPLOY_KNOWN_HOSTS 和 DEPLOY_SSH_KEY 五个 Secrets，部署开关默认关闭。DEPLOY_SSH_KEY 是部署专用钥匙：服务器在 `authorized_keys` 中以 `restrict,command="/usr/local/sbin/nodemail-deploy-gate"` 限制它，只能执行 `scripts/deploy-gate.sh` 提供的 `part`、`assemble`、`deploy`、`status` 四个请求：镜像包分成 16 MB 的小块逐块上传并校验（服务器网络会重置长时间传输），拼接后整体校验，且镜像只能带 `nodemail:<sha>` 标签；部署在服务器后台运行，Actions 轮询进度，SSH 断线不会打断部署。部署脚本（`scripts/deploy.sh` 等五个文件）由作者从本仓库安装到服务器 `/usr/local/lib/nodemail-deploy/`，上传的内容不会在主机上执行；这些脚本有变化时需要重新安装。服务器侧 `/opt/nodemail/.deploy/site-profile.json` 保存原有域名等公开设置，文件不进入发行仓库。部署保留原 .env、数据库及数据挂载；迁移摘要变化即拒绝，失败恢复旧镜像。

安装者使用 installer/，不需要这些作者部署脚本。源码与运行镜像不包含 production Secrets 或服务器 profile。测试保留于仓库，运行镜像不包含部署或测试工具。
