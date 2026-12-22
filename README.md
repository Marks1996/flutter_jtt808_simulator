# JT/T808 模拟器

基于 Flutter 的 **JT/T 808-2013 原生 TCP 终端模拟与联调工具**。以同工作区 `jtt808-simulator` 的实际线路、行程、监控和报文功能为依据，结合公开协议实现补齐注册鉴权、心跳与严格报文校验。

## 已实现

- **控制台**：终端选择、真实连接状态、心跳、立即位置上报、最新收发统计、当前位置、任务进度与最近报文。
- **终端管理**：多终端新增/修改/删除，服务器、12 位手机号、注册身份、GBK 车牌、鉴权码、上报间隔；批量连接/断开。没有宣称经过大规模并发压测。
- **完整会话**：TCP → 注册 → 保存鉴权码 → 鉴权成功后在线；已有鉴权码直接鉴权；拒绝、超时和远端断线可见。自动重连默认关闭，可选开启，手动断开会取消。
- **位置与报警**：WGS84 经纬度、速度、海拔、方向、里程，ACC/定位与常见报警开关、完整 32 位 HEX 标志。行驶中仍可修改报警/状态，坐标由任务推进。南西半球标志与实际坐标自动保持一致。
- **线路与任务**：支持地图可视化选点、起终点与途经点调整，接入可配置的 OSRM 和高德官方驾车路径规划；保留 WGS84 CSV 编辑/导入/导出、轨迹预览、按速度和真实经过时间回放、循环、暂停/继续/停止。规划结果保持 WGS84，累计里程保留起始值。接入与授权说明见 [docs/ROUTE_PLANNING.md](docs/ROUTE_PLANNING.md)。
- **协议日志**：收发方向、终端/消息 ID/HEX 搜索、报文详情、冻结显示、清除、复制和 JSON 导出；最近 2000 条保存在内存，累计计数不受日志裁剪影响。
- **本地工作区**：Hive 保存终端、鉴权码、线路、任务定义和主题；导入覆盖前确认；保存失败可重试；读取失败不覆盖原数据。重启和导入均不会自动连接或运行任务。
- **UI**：中英文、浅色/深色/跟随系统，桌面侧栏与移动底部导航，空/错/禁用状态。按 Impeccable Operate 和 Taste Skill 应用界面规范设计，没有虚构在线设备或统计。
- **地图**：中国大陆接入默认选择天地图官方底图与中文注记，配置自有 Key 后加载；未配置时明确提示且不发送瓦片请求。高德为默认驾车规划服务，Key 与地图 Key 分别配置。已有 OSM/OSRM 选择、授权高德/百度图源及自定义地址保留，不强制覆盖；天地图/高德/百度分别保存可空 Key，OSM/OSRM 使用自定义连接地址。所有线路与 JT808 上报保持 WGS84，加载失败可离线查看。配置入口与大陆实网验收清单见 [docs/CHINA_ACCESS.md](docs/CHINA_ACCESS.md)，图源比较见 [docs/BASEMAPS.md](docs/BASEMAPS.md)。

停止任务后终端仍可在线并上报静止位置；**断开连接**才停止该终端的通信与重连。

另提供 **免 Key 公共服务预设**：Esri World Imagery 卫星影像、公共 OSRM 与 FOSSGIS OSRM，点击填入后应用即可使用，地址仍可编辑。不可达的 OSM 快捷入口已替换；影像在北京 12/14/16/19 级均实际打开确认正常，不含中文道路注记。收集来源、使用条件和直连结果见 [docs/KEYLESS_SERVICES.md](docs/KEYLESS_SERVICES.md)。

## 启动

项目使用 **标准 Flutter 3.47.8 / Dart 3.13.7**，已记录 `.fvmrc`。全局 OpenHarmony 分支与当前 `shadcn_ui` 的平台枚举不兼容，使用项目 SDK 而非更改全局 SDK。

```bash
cd flutter_jtt808_simulator
fvm use 3.47.8
fvm flutter pub get
fvm flutter run -d macos
```

没有 FVM 时，在标准 Flutter 3.47.8 环境执行对应 `flutter` 命令即可。若镜像源超时，可将该条命令的 `PUB_HOSTED_URL` 设为 `https://pub.dev`。

已生成 macOS、Android、iOS、Windows 工程。Windows 可执行 `fvm flutter run -d windows`；Android 可执行 `fvm flutter run -d <device-id>`；iOS 需要 Xcode、原生依赖下载和适当的签名配置。Linux 工程需在相应环境用 Flutter 官方命令生成。

### 本地联调

在另一个终端启动**只监听本机回环地址**的测试平台：

```bash
fvm dart run tool/mock_jt808_server.dart 7100
```

1. 在应用中新增终端，服务器设为 `127.0.0.1:7100`，首次鉴权码留空，然后连接。
2. 测试平台会返回 `LOCAL-TEST`，模拟器完成鉴权并在本机保存。随后可以手动上报、观察定时上报或启动轨迹任务。
3. 测试平台收到首次位置后主动查询当前位置。命令行还支持 `query`、`interval 2`、`text 测试消息`、`quit`，分别测试查询、参数下发、GBK 文本和关闭。
4. Android 模拟器访问宿主机通常使用 `10.0.2.2`；真实手机应填写真实平台的可达局域网地址，`127.0.0.1` 指向手机自己。此附带测试平台为避免暴露端口，不能从其他物理设备访问。

测试平台只用于联调，不是生产服务器。上次连接其他平台留下的鉴权码应先清空，重新注册。

## 支持消息

| 消息 | 能力 |
|---|---|
| `0x0100` / `0x8100` | 2013 注册与关联注册应答 |
| `0x0102` / `0x8001` | 鉴权与关联通用应答 |
| `0x0002` | 真实定时心跳与应答超时 |
| `0x0200` | 28 字节位置体、里程附加项；UTC+8 BCD 时间 |
| `0x8201` / `0x0201` | 查询最新位置并带平台流水应答 |
| `0x8202` | 临时跟踪，停止/到期恢复原间隔 |
| `0x8103` | 原子设置参数，仅 `0x0001` 心跳和 `0x0029` 位置间隔，范围 1–3600 秒 |
| `0x8104` / `0x8106` / `0x0104` | 全部/指定参数查询，仅返回实际支持项 |
| `0x8300` / `0x0001` | GBK 文本日志及通用应答 |
| 其他下行指令 | 明确记录不支持，必要时返回结果 3，不伪装成功 |

编解码支持 TCP 半包/粘包、反转义、全头加消息体 XOR、BCD、长度校验和 16 位流水回绕。普通消息体上限为 1023 字节；2019、加密和分包明确拒绝。

## 线路 CSV

完整示例在 `examples/illustrative_route.csv`。首行必须显式标注坐标系：

```csv
# WGS84
latitude,longitude,speed
39.904200,116.407400,40
39.906200,116.407400,30
```

速度单位 km/h，2–10000 个点，回放速度 1–200 km/h。手动位置允许 0 km/h。插值是坐标折线回放，不做道路吸附；循环回放结束后重新从起点开始。BD09/GCJ02 数据不会静默转换为 WGS84。

## 验证

```bash
fvm flutter analyze --no-pub
fvm flutter test --no-pub --test-randomize-ordering-seed=20261030
fvm flutter build macos --debug --no-pub
fvm flutter build apk --debug --no-pub
```

最新瓦片预设验证（2026-10-30）：随机顺序运行的 **201 项测试全部通过**；另完成 4 项组件渲染检查，查看手机/桌面浅深主题的 8 张图片。替代的 Esri World Imagery 在北京 12/14/16/19 级均直接返回正常 JPEG，已逐张打开；OSM 和 GeoQ 本次超时，Esri 道路图高缩放返回无数据占位图，均未作为新预设。本轮没有重新执行原生构建，单次本机成功不等于目标大陆全网稳定可达。

历史构建记录（2026-10-25）：macOS Debug 与 Android Debug APK 构建通过；当时另完成 12 张三尺寸浅深主题渲染检查。详细记录见 [docs/VERIFICATION.md](docs/VERIFICATION.md)。

测试包括独立公开 HEX fixture、GBK、错误/边界帧、真实 `ServerSocket` 回环注册鉴权与指令、路线推进、单一定时发送、暂停/断开、Hive 重开与损坏保护，以及中英文、浅深色、390/1440 布局和表单交互。

界面预览按需生成到 `output/previews/`，不纳入版本管理。预览使用离线测试工作区，不会自动保存到真实应用或连接平台。生成预览时指定本机 CJK 字体，运行：

```bash
SIMULATOR_PREVIEW_FONT=/path/to/cjk-font.ttf \
  fvm flutter test tool/render_previews.dart --no-pub --update-goldens
```

iOS 模拟器构建本次被 `file_picker` 的原生依赖 `DKImagePickerController` 的 GitHub 克隆超时阻断；已尝试完整网络权限，尚未通过，因此不能将生成工程等同于 iOS 构建/真机验证完成。网络可达后运行 `fvm flutter build ios --simulator --debug` 复验。

## 数据与边界

工作区导出包含鉴权码、地图及路径规划 Key、各图源地址及其中的令牌，原始报文也可能包含鉴权内容；本地 Hive 存储没有额外加密。请使用测试终端，妥善保管导出文件。**在线底图开关默认开启**，天地图 Key 配置完成后，有坐标的预览和地图建线才会请求底图与中文注记；Key 缺失时不发请求，不自动切换海外图源。点击驾车规划才会向所选规划服务发送选点；这与底图开关独立。其他终端数据仅发送至用户配置的平台。

当前不含：2019、1078 音视频、加密/分包、百度道路规划、随机停留/扰动、定时计划和十万辆压测承诺。移动端遵守系统前后台调度，不提供后台常驻通信保证。

参考来源、旧实现缺陷、明确的新设计值以及两个 UI Skill 的使用方式见 [docs/REFERENCES.md](docs/REFERENCES.md)；平台配置见 [SETUP.md](SETUP.md)。

## 许可协议

本项目采用 [MIT + NO CLAUDE License (MITNC-1.0)](LICENSE)（`SPDX-License-Identifier: LicenseRef-MITNC-1.0`）。该协议为 Source-Available 协议（非 OSI 认证的开源协议），具体授权范围与排除条款以 [LICENSE](LICENSE) 全文为准。

仓库中引用的第三方代码保留其原始许可协议（例如 `lib/src/features/simulator/data/maps/GCOORD_LICENSE`）。
