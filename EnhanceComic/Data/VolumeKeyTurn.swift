import AVFoundation
import MediaPlayer
import UIKit

/// 音量键翻页（本地阅读器）：把「系统音量变化」当成翻页信号。
/// 监听 AVAudioSession.outputVolume 的 KVO——音量加 = 下一页，音量减 = 上一页；
/// 每次触发后立刻把音量拨回原值（iOS 不允许直接设系统音量，只能借
/// MPVolumeView 里的 UISlider；它必须挂在 window 层级上才生效）。
/// 音量键翻页开着时用户按音量键不会真的改变音量，静音/外放状态不受影响。
final class VolumeKeyTurn {

    static let shared = VolumeKeyTurn()

    /// 主线程回调。true = 音量加（下一页），false = 音量减（上一页）。
    var onTurn: ((Bool) -> Void)?

    private var obs: NSKeyValueObservation?
    private var last: Float = 0
    private var holder: MPVolumeView?

    func start() {
        guard obs == nil else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(true, options: [])
        last = session.outputVolume
        obs = session.observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let self, let nv = change.newValue else { return }
            let prev = self.last
            self.last = nv
            // 一次按键通常跨多个小步（系统按 1/16 步进），整段视为一次翻页
            guard abs(nv - prev) > 0.001 else { return }
            DispatchQueue.main.async {
                self.onTurn?(nv > prev)
                self.restore(to: prev)
            }
        }
        // 隐藏的 MPVolumeView：供 restore 用，必须真的进 window 层级
        guard holder == nil,
              let win = UIApplication.shared.connectedScenes
                  .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first
        else { return }
        let v = MPVolumeView(frame: CGRect(x: -120, y: -120, width: 1, height: 1))
        v.isHidden = true
        win.addSubview(v)
        holder = v
    }

    func stop() {
        obs?.invalidate()
        obs = nil
        holder?.removeFromSuperview()
        holder = nil
    }

    private func restore(to v: Float) {
        guard let holder else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak holder] in
            guard let holder else { return }
            // MPVolumeView 的 slider 可能懒创建；找不到就算了——翻页已生效，只是这次音量真变了
            if let s = holder.subviews.first(where: { $0 is UISlider }) as? UISlider {
                s.setValue(v, animated: false)
            }
        }
    }
}
