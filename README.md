# ClashRoot

<p align="center">
  <img src="./android/app/src/main/res/drawable/alarm_off.png" alt="Logo" width="50" height="50">
<img src="./assets/aaa.png" alt="Logo" width="100" height="100">
<img src="./android/app/src/main/res/drawable/alarm_on.png" alt="Logo" width="50" height="50">
</p>

<h3 align="center">ClashRoot</h3>

<p align="center">
  基于Flutter框架的Clash内核控制器,仅限KernelSU<br>
  订阅切换、内核启停、分应用分流<br>
  <a href="https://github.com/4evergr8/ClashRoot/issues/new">🐞故障报告</a>
  ·
  <a href="https://github.com/4evergr8/ClashRoot/issues/new">🏹功能请求</a>
</p>

## 目录

- [主要功能](#主要功能)
- [Screenshots](#screenshots)
- [食用方法](#食用方法)
- [配置说明](#配置说明)
- [编译](#编译)
- [引用](#引用)
- [更新日志](CHANGELOG.md)

## 主要功能

- 底部三栏导航：概览 / 分流 / 控制，Material 3 风格，顶栏可一键切换浅色 / 深色模式（默认跟随系统）
- 概览页集成内核状态卡（运行状态、TUN 设备 / 协议栈 / DNS 模式、控制端口、PID、内存占用与一键启停开关）
- 磁贴控制核心启停
- 分应用代理，支持白名单（`include-package`）和黑名单（`exclude-package`）模式，支持仅看已选与长按复制包名
- 概览页内管理订阅：批量添加 Clash 订阅、点按卡片切换订阅、星标收藏置顶、删除、单个刷新与下拉批量更新
- 从响应头自动获取订阅名称和流量信息，卡片展示流量进度条、到期时间与上次更新时间
- 订阅更新时间取自订阅文件的修改时间
- 概览页底部常驻「WebUI」「添加订阅」快捷按钮，单手操作即可触达
- 查看核心进程状态与内存指标、查看并导出内核日志、测试配置文件
- 节点与延迟信息可通过「WebUI」查看（App 内不再单独设节点列表页）

## Screenshots

<table>
  <tr>
    <td width="33%" align="center">
      <img src="./assets/overview-dark.jpg" width="100%" alt="概览 - 深色模式"><br>
      <sub>概览（深色）</sub>
    </td>
    <td width="33%" align="center">
      <img src="./assets/split-dark.jpg" width="100%" alt="分流 - 深色模式"><br>
      <sub>分流（深色）</sub>
    </td>
    <td width="33%" align="center">
      <img src="./assets/control-dark.jpg" width="100%" alt="控制 - 深色模式"><br>
      <sub>控制（深色）</sub>
    </td>
  </tr>
  <tr>
    <td width="33%" align="center">
      <img src="./assets/overview-light.jpg" width="100%" alt="概览 - 浅色模式"><br>
      <sub>概览（浅色）</sub>
    </td>
    <td width="33%" align="center">
      <img src="./assets/split-light.jpg" width="100%" alt="分流 - 浅色模式"><br>
      <sub>分流（浅色）</sub>
    </td>
    <td width="33%" align="center">
      <img src="./assets/control-light.jpg" width="100%" alt="控制 - 浅色模式"><br>
      <sub>控制（浅色）</sub>
    </td>
  </tr>
</table>  

## 食用方法

1. 前往[Release](https://github.com/4evergr8/ClashRoot/releases)下载对应架构的APK和ClashRoot.zip
2. 在KernelSU内安装ClashRoot.zip,授予ClashRoot应用root权限,重启设备
3. 由于每次构建会生成不同的签名,只有开启核心破解后才能更新app,无法更新请前往模块目录手动安装apk
4. 添加订阅后点击订阅卡片选中它,软件会把该订阅的链接与文件路径写入`config.yaml`的`proxy-providers`,并重启核心
5. **首次安装必须先选中一次订阅**:模块内置的`config.yaml`里provider没有url,未选中过订阅时核心拿不到可用节点
6. 前往WebUI观察运行情况

## 配置说明

### data.yaml 软件数据

位于模块目录`/data/adb/modules/ClashRoot/data.yaml`,由软件维护。

```yaml
ua: "clash.meta"
#下载订阅时使用的User-Agent
port: 9090
#软件打开的控制端口,需要和配置中的端口对应
timeout: 10000
#下载订阅超时,毫秒
url: "https://www.google.com"
#节点测速链接
secret: "111111"
#Clash API密码,切换订阅时会自动写入config.yaml的secret字段
testtimeout: 3000
#节点测速超时,毫秒
expected: 200
#节点测速返回码,只有匹配的返回码才算alive
subscriptions:
  - id: "example"
    #订阅的ID,链接标准化后,进行SHA256计算,取前8位,同时用作文件名
    link: "https://raw.githubusercontent.com/4evergr8/FlutterClashRoot/refs/heads/main/ClashRoot/config.yaml"
    #订阅下载链接
    label: "测试订阅"
    #订阅显示名称
    upload: 536870912000
    #订阅已使用上传流量(来自服务商)
    download: 536870912000
    #订阅已使用下载流量(来自服务商)
    total: 1073741824000
    #订阅套餐总量(来自服务商)
    expire: 1775696117
    #订阅到期时间(来自服务商)
    favorite: true
    #是否收藏订阅,收藏的订阅会被置顶
    select: true
    #是否选中订阅
```

订阅的「上次更新」不保存在此文件中,而是读取`/data/adb/modules/ClashRoot/config/$id.yaml`的文件修改时间,
因此通过其他方式(如核心按`interval`自动拉取)更新订阅后,软件显示的时间也会同步。

### config.yaml 核心配置

位于模块目录`/data/adb/modules/ClashRoot/config.yaml`,即Clash/Mihomo的运行配置,规则、代理组、DNS等均在此维护。

切换订阅时,软件只改动`proxy-providers`的**第一个**provider,其余内容原样保留:

```yaml
proxy-providers:
  provider:
    type: http
    url: ""
    #切换订阅时写入该订阅的link
    path:
    #切换订阅时写入 ./config/$id.yaml,即订阅文件
    interval: 10800
    size-limit: 0
    header:
      User-Agent:
        - "clash.meta"
    exclude-filter: "订阅|频道|到期|官网|剩余|RU|俄罗斯|🇷🇺"
```

几点说明:

- `path`使用相对路径,基准目录是核心的`-d`目录,即模块根目录
- 切换订阅时,若`data.yaml`中设置了`secret`,会一并写入本文件的`secret`字段;未设置则不写入
- 分应用分流的名单写入本文件的`tun`段(`include-package`白名单 / `exclude-package`黑名单),保存后自动重启核心

## 编译

本项目使用GitHub Action编译,无需本地环境。

在Actions页面手动运行`ClashRoot`工作流,可选填写`version`参数:

| 输入 | 行为 |
| --- | --- |
| 留空 | 沿用当前版本号,只在版本后追加commit hash,**不产生提交** |
| `2.2.4` | 写入`pubspec.yaml`与`ClashRoot/module.prop`,`versionCode`各+1,版本号追加commit hash,并自动提交推送 |

产物有两个:

- `ClashRoot-Module`:模块压缩包,内含Smart内核(vernesong/mihomo)、metacubexd、geoip/geosite
- `ClashRoot-APK`:应用安装包

模块包在APK编译**之前**上传,所以即使APK编译失败,模块包依然可以下载。

## 引用

- 本项目采用GitHub Action进行编译
- 部分软件界面参考[chen08209/FlClash](https://github.com/chen08209/FlClash)
- Smart内核来自[vernesong/mihomo](https://github.com/vernesong/mihomo)的`Prerelease-Alpha`预发布版
- WebUI来自[MetaCubeX/metacubexd](https://github.com/MetaCubeX/metacubexd)
- 规则集合来自[Loyalsoldier/v2ray-rules-dat](https://github.com/Loyalsoldier/v2ray-rules-dat)
