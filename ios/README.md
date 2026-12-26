# 理财收益日历 iOS 版

功能和电脑版基本一致，净值由手机直接查询，不用开着电脑。没有上架 App Store，需要用 Xcode 自己装到手机上。

## 需要准备

- Apple 芯片的 Mac，装好 Xcode（在 Xcode 27 上编译过）
- iOS 17.5 以上的 iPhone；iOS 26 起界面为 Liquid Glass，更早的系统显示普通样式
- 一个 Apple 账户，免费的就可以

## 装到手机

1. 双击 `LedgerCalendar.xcodeproj` 用 Xcode 打开。
2. Xcode → Settings → Apple Accounts，登录自己的 Apple 账户。
3. 左侧点最上面的 LedgerCalendar，选 Signing & Capabilities：
   - Team 选自己的名字（Personal Team）。
   - Bundle Identifier 里的 `yourname` 改成自己的英文名或任意字母，不能和别人重复。以后更新时要填同一个，否则会装成另一个 App。
4. 手机用数据线连上，点「信任」，在 Xcode 顶部的设备列表里选这台手机。
5. 手机：设置 → 隐私与安全性 → 开发者模式，打开并重启。
6. 在 Xcode 按 ⌘R。第一次会提示未受信任：设置 → 通用 → VPN 与设备管理 → 点自己的账户 → 信任，再打开 App。

第一次连接手机时，Xcode 会复制系统调试文件，要等几分钟到二十几分钟。

免费账户签名 7 天后失效，连上手机再按一次 ⌘R 就能继续用，记录还在。**不要删 App，删了账本会一起删掉。**

## 和电脑版的区别

- 打开 App 时更新净值，开着时每隔半小时左右再查一次。App 关着时不会更新。
- 账本只存在手机里，和电脑版不会自动同步。
- 设置里可以导出账本备份，也可以导入。导入时可以选备份文件，或多选电脑版 `data` 文件夹里的 JSON。

## 文件

| 文件 | 作用 |
|---|---|
| `LedgerCalendar/Web/index.html` | 页面内容和全部计算 |
| `LedgerCalendar/LedgerViewController.swift` | 原生标签栏、导航栏和玻璃控件，以及导入导出 |
| `LedgerCalendar/LedgerStore.swift` | 读写手机里的账本 |
| `LedgerCalendar/BankClient.swift` | 向招行和中债的公开网页查询 |

本项目与招商银行无关，结果仅供记账参考，不构成投资建议。
