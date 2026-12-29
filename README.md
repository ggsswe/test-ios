# 清页扫描 · QingScan

iOS 17+ 原生扫描工具。VisionKit 扫描纸质文件，Vision 在设备上提取简体中文和英文，支持相册导入、逐页校对、排序和系统分享。Word 和 TXT 使用校对后的文字，PDF 保留扫描图像。复杂排版和表格需要手动整理。原图和校对文字自动保存在应用内。重要文件请另存到“文件”，删除应用可能会丢失本机记录。

## 构建与安装

进入 [Actions](../../actions) 查看 QingScan iPhone 的运行结果。构建成功后，从 Artifacts 下载 QingScan-unsigned 并解压。里面的 QingScan.ipa 没有签名，需要在自己的设备上签名后才能运行。Windows 用户可使用 [AltStore Classic](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) 安装和续签。请勿向仓库提交账户、证书或扫描材料。

Mac 上可直接打开 QingScan.xcodeproj，设置自己的 Team 和唯一 Bundle Identifier 后运行。执行 `bash Tests/check.sh` 可验证 Word 输出。

## 真机验收

用两页测试材料检查连续扫描、相册导入、文字纠错、页面前移和删除。导出 Word 检查中文、分页与特殊字符，再核对 PDF 页序。识别结果需要人工核实。

## 1.1 文件管理

扫描后点“新建”可开始另一份文件。点左上角历史记录查看、搜索或打开原件。顶部文件夹按钮可新建或管理文件夹，删除文件夹会将文件移入未分类。文件旁的省略号提供重命名、移动和删除。点“选择”勾选文件，批量移动或按 PDF、Word、TXT 分别导出到系统分享面板。接收应用可能限制多文件分享。删除扫描件无法撤销。
