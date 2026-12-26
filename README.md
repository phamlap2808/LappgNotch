# LappgNotch

App macOS hiển thị CPU, GPU, RAM, mạng, pin, Focus và thông báo từ Claude Code, Hermes Agent ngay tại notch.
Giao diện notch dùng [DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit).

Yêu cầu: macOS 14 trở lên, Xcode có Swift 6. Trên máy không có notch, bảng và thông báo hiện dạng khung nổi (chưa thử trên máy thật).

## Cài đặt

```bash
scripts/build-app.sh
```

```bash
open dist/LappgNotch.app
```

Muốn dùng lâu dài, chép `dist/LappgNotch.app` vào `/Applications`.
Script ký bằng chứng chỉ Apple Development nếu có, nếu không thì ký ad-hoc. Bản này chưa được notarize nên chỉ hợp để chạy trên máy đã build.

## Sử dụng

- Bình thường notch hiện ba vạch CPU, GPU, RAM và phần trăm CPU ở bên trái; bên phải là trạng thái Claude hoặc Hermes, hoặc pin khi không có phiên nào.
- Rê chuột vào notch để mở bảng đầy đủ: mạng, Focus và pin nằm hai bên notch, dưới là các phiên Claude, Hermes và lịch sử CPU, GPU, RAM. Muốn bảng luôn mở, chọn **Mở bảng theo dõi** ở thanh menu.
- Bấm vào thông báo hoặc phiên để quay lại đúng cuộc trò chuyện trong app Claude hoặc Hermes. Phiên chạy trong terminal hay trình soạn thảo thì app đó được đưa ra trước, chưa chọn đúng tab.
- Rê chuột lên thông báo để giữ nó lại; bấm dấu × để đóng mà không mở.

## HUD

Khi bạn chỉnh âm lượng hoặc độ sáng, cắm hoặc rút sạc, hay pin tụt xuống 20% và 10%, notch hiện mức mới trong chốc lát. Mỗi loại có công tắc riêng trong **Cài đặt…**.

- Mặc định HUD của macOS vẫn hiện song song. Bật **Thay HUD của macOS** để app tự xử lý phím âm lượng và độ sáng; việc này cần quyền Accessibility. ⇧⌥ vẫn chỉnh nấc nhỏ, ⌥ vẫn mở Cài đặt hệ thống.
- Độ sáng chỉ theo dõi màn hình trong của máy, qua framework riêng `DisplayServices` của Apple, nên có thể hỏng ở phiên bản macOS sau. Thay đổi nhỏ dần do cảm biến ánh sáng được bỏ qua.
- Thiết bị không cho chỉnh âm bằng phần mềm (như nhiều màn hình HDMI) không có HUD âm lượng.

## Khay tệp

Kéo tệp từ Finder tới notch, bảng tự mở để bạn thả vào khay. Từ khay, kéo tệp sang app khác, bấm đúp để mở, hoặc gửi qua AirDrop. Khay chỉ giữ lối tắt: dọn khay không xoá tệp gốc. Có thể thêm bằng lệnh `open -a LappgNotch <tệp>`.

## Nhạc

Bảng hiện bài đang phát từ Music hoặc Spotify, kèm nút lùi, phát/dừng, tới. App chỉ biết bài hát từ lần đổi bài hay phát/dừng đầu tiên sau khi mở. Nhạc trong trình duyệt không hiện.

## Thông báo từ Claude Code

Mở **Cài đặt…** từ thanh menu rồi bấm **Kết nối**. App thêm hook vào `~/.claude/settings.json`, giữ nguyên hook khác và tạo bản sao lưu `settings.json.lappgnotch-<thời gian>.bak`. Tệp được ghi lại với các khoá xếp theo bảng chữ cái. **Ngắt kết nối** chỉ gỡ hook của app.

| Thông báo | Sự kiện hook |
| --- | --- |
| Claude cần cấp quyền, có câu hỏi hoặc chờ bạn | `PermissionRequest`, `Notification` |
| Claude đã xong, kèm thời gian và câu trả lời rút gọn | `Stop` |
| Xong task 2/5 | `TaskCreated`, `TaskCompleted` |
| Claude dừng vì lỗi | `StopFailure` |

Hook chuyển JSON qua Unix socket `~/Library/Application Support/LappgNotch/hook.sock`, chỉ tài khoản của bạn truy cập được. App không mở cổng mạng, không gửi dữ liệu ra ngoài và không lưu nội dung phiên. App không chạy thì hook thoát ngay, không cản Claude.

Phiên Claude Code chạy trên cloud hoặc máy khác không gọi hook trên máy này nên sẽ không hiện.

## Thông báo từ Hermes Agent

Mở **Cài đặt…** → **Hermes Agent** → **Kết nối**. App chép một plugin nhỏ vào `~/.hermes/plugins/lappgnotch` rồi chạy `hermes plugins enable lappgnotch`, nên chính Hermes sửa `config.yaml`. **Ngắt kết nối** chạy `hermes plugins remove lappgnotch`.

| Thông báo | Hook của Hermes |
| --- | --- |
| Hermes cần cấp quyền, có câu hỏi hoặc cần mật khẩu | `on_human_input_request`, `on_session_prompt` |
| Hermes đã xong, kèm thời gian và câu trả lời rút gọn | `post_llm_call`, `on_session_end` |
| Xong task 2/5 | `post_tool_call` của công cụ `todo_list` |
| Hermes dừng vì lỗi | `on_session_end` |

Plugin chỉ quan sát, dùng chung socket với hook Claude và bỏ qua mọi lỗi, nên app không chạy thì Hermes vẫn bình thường. Subagent không hiện thành phiên riêng. Chỉ hỗ trợ profile mặc định ở `~/.hermes`. Đã thử với Hermes Agent 1.0.8.

## Quyền cho Focus

macOS không có API công khai cho biết tên Focus. App đọc `~/Library/DoNotDisturb/DB`, và macOS đòi **Full Disk Access** cho việc này. Đây là quyền rộng và không bắt buộc: không cấp thì biểu tượng Focus kèm dấu "?", mọi phần khác vẫn chạy.

Đây là định dạng nội bộ nên có thể đổi theo phiên bản macOS. Focus bật theo lịch có thể không được ghi ở đó và bị hiện là tắt.

## Nguồn số liệu

- CPU: `host_processor_info`, trung bình mọi lõi.
- GPU: `PerformanceStatistics` của `IOAccelerator` (không phải API có tài liệu chính thức).
- RAM: app + wired + nén, gần với "Memory Used" trong Activity Monitor.
- Mạng: tổng các cổng `en*`.
- Pin: `IOPowerSources`.

Cập nhật mỗi 2 giây.

## Phát triển

```bash
swift test
```

Thử cài/gỡ plugin với Hermes thật trong thư mục tạm:

```bash
LAPPG_HERMES_HOME=/tmp/hermes-thu swift test --filter HermesInstallTests
```

`Sources/LappgCore` chứa phần đo và xử lý sự kiện, `Sources/LappgNotch` chứa giao diện.

## Giấy phép

[GNU GPL v3](LICENSE) trở lên. Thành phần bên thứ ba: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Khay tệp, điều khiển nhạc, thay HUD và ẩn khi toàn màn hình lấy ý tưởng từ [boring.notch](https://github.com/TheBoredTeam/boring.notch) (GPL v3).
