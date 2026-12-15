import AppKit
import QuickRecordCore
import SwiftUI

/// The window shown when a recording was stopped because free disk space fell below the
/// limit set in settings: what happened, the numbers, which disk, and whether the
/// recording up to that point was saved.
struct LowDiskSpaceView: View {
    let stop: LowDiskSpaceStop
    let openSettings: () -> Void
    let close: () -> Void

    private var diskName: String {
        let values = try? stop.volume.resourceValues(forKeys: [.volumeLocalizedNameKey])
        return values?.volumeLocalizedName ?? stop.volume.path
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: "externaldrive.fill.badge.exclamationmark")
                    .font(.system(size: 40))
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(L(ko: "저장 공간이 부족해 녹화를 멈췄습니다", en: "Recording stopped: the disk is almost full", ja: "空き容量が不足したため録画を停止しました", zh: "磁盘空间不足，录制已停止"))
                        .font(.title2.bold())
                        .fixedSize(horizontal: false, vertical: true)
                    Text(L(ko: "디스크 여유 공간이 설정한 한계보다 적어져 녹화를 자동으로 끝냈습니다.",
                           en: "Free disk space fell below the limit set in settings, so the recording was ended automatically.",
                           ja: "ディスクの空き容量が設定した下限を下回ったため、録画を自動的に終了しました。",
                           zh: "磁盘可用空间低于设置的下限，录制已自动结束。"))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text(L(ko: "디스크", en: "Disk", ja: "ディスク", zh: "磁盘")).foregroundStyle(.secondary)
                    Text(diskName).bold()
                }
                GridRow {
                    Text(L(ko: "남은 공간", en: "Free space", ja: "空き容量", zh: "可用空间")).foregroundStyle(.secondary)
                    Text(ByteFormat.string(stop.availableBytes)).bold().foregroundStyle(.orange)
                }
                GridRow {
                    Text(L(ko: "설정한 한계", en: "Limit", ja: "設定した下限", zh: "设置的下限")).foregroundStyle(.secondary)
                    Text(ByteFormat.string(stop.limitBytes)).bold()
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))

            if let item = stop.savedItem {
                Label(L(ko: "멈추기 전까지 녹화한 \(item.durationText) 분량의 영상은 저장했습니다.",
                        en: "The \(item.durationText) recorded before the stop was saved.",
                        ja: "停止するまでに録画した \(item.durationText) 分の映像は保存しました。",
                        zh: "停止前录制的 \(item.durationText) 视频已保存。"),
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let error = stop.saveError {
                Label(L(ko: "영상을 저장하지 못했습니다: \(error.userMessage)",
                        en: "The recording could not be saved: \(error.userMessage)",
                        ja: "映像を保存できませんでした: \(error.userMessage)",
                        zh: "无法保存视频：\(error.userMessage)"),
                      systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(L(ko: "다시 녹화하려면 파일을 정리해 공간을 비우거나, 설정 › 저장소에서 한계 값이나 저장 폴더를 바꾸세요.",
                   en: "To record again, free up space, or change the limit or the recordings folder in Settings › Storage.",
                   ja: "再び録画するには、ファイルを整理して空き容量を増やすか、設定 › ストレージで下限や保存フォルダを変更してください。",
                   zh: "要再次录制，请清理文件释放空间，或在 设置 › 存储 中更改下限或保存文件夹。"))
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                if let url = stop.savedURL {
                    Button(L(ko: "Finder에서 보기", en: "Show in Finder", ja: "Finderで表示", zh: "在访达中显示")) {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                Spacer()
                Button(L(ko: "저장소 설정", en: "Storage Settings", ja: "ストレージ設定", zh: "存储设置"), action: openSettings)
                Button(L(ko: "확인", en: "OK", ja: "OK", zh: "好"), action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
