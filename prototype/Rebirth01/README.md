# AutoLedger Lab · Rebirth 01

这是对现有支付截图识别、酒店水单、待核对和导出的隔离体验实验。核心问题很窄。住店后手上有一张支付截图和一份结清水单，能否同时保留两份凭证，又让同一笔金额只出现一次？

## 直接体验

使用 Xcode 打开 [Rebirth.xcworkspace](Rebirth.xcworkspace)，选择 Rebirth 和 My Mac 或 iPhone 模拟器。运行时只使用随附的虚构资料。

1. 在首页点「用两张样例试一试」。系统在设备上读图，PDFKit 读取水单的文字层。两份文件的商户、日期、币种、金额相同时，界面提示可以合记。
2. 轻点水单，在原件中比较总额 CAD 186.40 与结清后余额 0.00。返回后选择「两份凭证，记 1 笔」，应看到 1 笔、2 份、CAD 186.40。
3. 试试「撤销」和「拆开核对」。当另一份凭证与已入账记录相符时，可选择只补凭证或另记一笔。另记需再次确认。
4. 导入 [coffee.png](Samples/coffee.png)，核实金额和日期，保存。CNY 38.50 和加元分开汇总。导出 PDF 应得到一页清单和三页凭证副本，CSV 只含明细。
5. 右上角省略号提供中英文切换、本机保存说明、付费概念和清空实验账本。清空不可撤销，只影响实验数据。

## 构建与验证

已在 macOS 和 iOS 模拟器验证。需要 Xcode、macOS 14 或更新系统，或 iOS 17 以上模拟器。本实验直接引用仓库内 AutoLedgerCore、OCRService 和 ReceiptParser，不需要更改主工程、Podfile 或安装模型。

```sh
cd prototype/Rebirth01
BUILD_DIR="$(mktemp -d)"
xcodebuild -workspace Rebirth.xcworkspace -scheme Rebirth \
  -derivedDataPath "$BUILD_DIR" -destination 'platform=macOS' -configuration Release build
open "$BUILD_DIR/Build/Products/Release/Rebirth.app"
xcodebuild -workspace Rebirth.xcworkspace -scheme RebirthTests \
  -derivedDataPath "$BUILD_DIR" -destination 'platform=macOS' -parallel-testing-enabled NO test
xcodebuild -workspace Rebirth.xcworkspace -scheme Rebirth \
  -derivedDataPath "$BUILD_DIR" -destination 'generic/platform=iOS Simulator' -configuration Release build
```

macOS 测试包含合成凭证的 Vision 识别、金额和日期、反例、去重、分拆、撤销、二进制属性列表回读、导出内容和桌面视图渲染。首次使用 Vision 时，系统准备识别资源可能较慢。测试直接验证真实识别，附带生成的 PDF、CSV 和 Mac 视图截图。界面中仅内置图片样例可在识别失败或超过 4 秒时改用随样例提供的文字，并会标明及要求确认。用户选择的图片永远不走样例替代。

## 工程边界

- 独立 Bundle ID 为 `studio.darkrio.AutoLedger.Rebirth01`。仅写入自身 Application Support 下的 `studio.darkrio.AutoLedger.Rebirth01/book.plist`。不读取正式账本、App Group、订阅、邮件或 CloudKit，不调用现网 API。系统文件选择器可能访问用户选择的云文件提供商。
- 只用于虚构样例。原件和草稿保存在同一本机文件里，采用原子替换并排除系统备份。iOS 写入使用完整文件保护。卸载、设备损坏或换机时无法依靠本实验恢复。导出的 PDF 包含凭证副本，由用户选择存放位置。CSV 不含附件。两者都不能导回为完整备份。
- 实验限制为总计 32 MB 凭证、每份 PDF 最多 12 页。扫描版 PDF 可能没有文字层。加密文件需要先解锁。规则只处理部分中英文交易格式，多笔截图请拆开。分币种汇总，不换汇。撤销保留上一次可撤销操作，退出或再次写入后失效。
- 只有字节相同的文件会被跳过。商户、日期、金额与币种相同只能提示可能重复，仍由人决定。支付日、入住日和结算日可能不同，本实验不承担自动对账或报销合规判断。
- 本实验不接入 StoreKit，无商品变更。包内的付费说明仅用于讨论。没有发布计划、正式数据库迁移或正式版兼容承诺。

如需重新绘制虚构样例或图标，分别在此目录运行 `swift Samples/generate_samples.swift Samples` 和 `swift Samples/generate_icon.swift`。项目品牌与素材使用范围遵循仓库现行的 [NOTICE](../../NOTICE)。
