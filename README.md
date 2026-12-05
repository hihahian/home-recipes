# 我家的菜谱

Web 和 Android 使用同一套 Flutter 应用与 Material 3 组件。先挑一道想吃的菜，按家里的口味搭配当天菜单，再打开菜谱逐步跟做。

## 本地运行

使用 Flutter 3.50.1。Android 本地构建需要 JDK 21、Android SDK 36 及 Flutter 指定的 NDK。

```sh
flutter pub get --enforce-lockfile
flutter test
flutter run -d chrome
flutter build web --release --web-content-hash --no-web-resources-cdn
flutter build apk --debug
```

Web 静态文件在 `build/web/`。用 HTTP 服务打开这个文件夹，例如 `python -m http.server 8080 --bind 127.0.0.1 --directory build/web`。首次完整载入后，浏览器可以离线打开；离线缓存需要 HTTPS 或 localhost。安卓调试包在 `build/app/outputs/flutter-apk/app-debug.apk`，使用独立的 `.debug` 应用标识，适合先试用。

Windows 下如果着色器编译器在中文路径报找不到 `runtime_effect.glsl`，可从 ASCII 路径运行项目与 Flutter SDK，例如用 `subst` 临时映射盘符。

蒸鸡蛋可以在菜谱中找到。点「开始跟做」，称重一步填 `100`，进入下一步即可看到 `150 克水`。复制成「我家做法」后，可以改加水比例、火力或计时。点「写一步」可以选准备、烹调、收尾的预设，也可以手动写或添加自己的选项。步骤右侧菜单可插入、复制、调序或存成选项。

在「设置 → 家庭成员」填写忌口和在家状态。在家的成员参与菜单提醒，自动搭配会避开命中的食材。「今日菜单」可分别保存早餐、午餐和晚餐，营养横条同时显示本餐预计和当天已记录的占比。点「本餐已吃 · 计入」才会累加。常见食材使用 [USDA FoodData Central](https://fdc.nal.usda.gov/download-datasets/) 的数据估算，未计入的食材和近似换算会列出。

在菜单的「用量与留餐」可以改任一食材的明确数量，其他食材会等比换算并显示原量。整锅吃不完，可选择本餐吃多少，把余量分给当天后续餐次或次日。保存菜单后，余量会出现在对应餐次。详见 [设计约定](DESIGN.md)。

在「设置 → DeepSeek 菜谱导入」为这台设备配置自己的 API 密钥，再从「菜谱 → AI 导入」提交文字、图片或两者。整理时保留原文单位和量词，例如 2 斤、半匙；缺量、范围和份数不明的项目会提示核对。带有明确数量的普通匙可以等比缩放，营养估算需要已知的匙型或重量。也可以按想法起草做法。导入先进入编辑器，确认后保存。密钥保存在本机安全存储。

## 双端同步

在「设置 → WebDAV 同步」填入同一个已有 HTTPS 文件夹、用户名和密码。若还没有同步文件，只在一台设备选「首台设备初始化」，其他设备选「加入已有数据」。连接测试会在该文件夹写入和清理一个临时文件。应用把菜谱、收藏、口味、家庭成员、步骤选项和每日菜单同步到 `home-recipes-v1.json`。浏览器默认只在当前页面会话保留登录，安卓默认通过设备安全存储记住登录。

Web 跨域时，请把实际网页来源加入 WebDAV 服务端的 CORS 白名单，允许 `GET`、`HEAD`、`PROPFIND`、`PUT`、`DELETE` 和预检 `OPTIONS`，放行 `Authorization`、`Cache-Control`、`Content-Type`、`Depth`、`If-Match`、`If-None-Match`，并通过 `Access-Control-Expose-Headers` 暴露 `ETag`。也可部署同源 HTTPS 反向代理，保留条件请求头、`412` 响应和对应资源的强 ETag。

坚果云在 Android 上使用原生 HTTP。用 `GET` 读取最新 ETag，无引号的版本标记按原值传入 `If-Match`。连接测试会验证过期写入收到 `412` 且内容保持原样。坚果云可能允许 `If-None-Match: *` 覆盖临时测试文件，应用会显示条件创建限制。普通 WebDAV 仍要求条件创建返回 `412`。

首台设备在初始化前再次确认云端文件不存在。坚果云上这次检查与写入之间仍有竞争窗口，两台设备同时初始化可能互相覆盖。日常同步发现文件缺失时会停止写入并保留本地数据。坚果云公开入口的网页预检会要求认证，网页直连可能需要同源代理。

两端各自保存改动。相同记录的并发修改会在「同步冲突」里出现另一份版本，处理前两个版本都有保留。

## GitHub 构建和更新

把项目放入选定的 GitHub 仓库。Android 直接检查**公开可下载**的 Release。仓库的网页部署是可选项，需先选定可见性并开启 GitHub Pages。

1. 在仓库 Actions Secrets 设置 `ANDROID_KEYSTORE_BASE64`、`ANDROID_STORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`。保管并在后续发版使用同一把发行签名密钥。
2. 如果要部署到 Pages，把发布来源设为 GitHub Actions，再设置仓库变量 `DEPLOY_GITHUB_PAGES=true`。每次推送到 `main` 后会自动部署。默认按仓库名生成路径，自定义域名根路径时可设置 `WEB_BASE_HREF=/`。
3. 修改 `pubspec.yaml` 的 `version`，每次增加 `+` 后的构建号，并推送与版本一致的标记，如 `v0.2.0` 对应 `0.2.0+2`。工作流检查代码并生成 Web 包。具备签名配置且标记尚未发布时，工作流生成签名 APK 并发布 Release。

正式 Android 版本启动时检查 Release。安装需要设备打开系统安装界面并确认。Web 发布后刷新即可进入新版；正在跟做的页面不会被强制刷新。
