# LappgNotch

[English](README.md) · **Tiếng Việt**

App macOS hiển thị CPU, GPU, RAM, mạng, pin, Focus và thông báo từ Claude Code, Hermes Agent ngay tại notch.
Giao diện notch dùng [DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit).

<img src="docs/images/dashboard.png" width="760" alt="Bảng mở ở notch: mạng, Focus, pin, ba phiên Claude và Hermes, lịch sử CPU, GPU, RAM">

Ảnh trong trang này dựng từ chính giao diện của app với dữ liệu mẫu.

Có cả [bản cho Windows 11](#bản-windows-11).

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

App mặc định là tiếng Anh. Muốn dùng tiếng Việt, vào **Settings…** → **General** → **Ngôn ngữ / Language**, chọn **Tiếng Việt** rồi mở lại app.

## Cập nhật

Mỗi ngày app hỏi GitHub một lần xem có bản mới không, và báo một lần ở notch. App không bao giờ tự cài: bấm **Cập nhật và mở lại** trong **Cài đặt…** thì app mới tải bản mới, đối chiếu với mã SHA-256 trên GitHub, thay bản cũ rồi mở lại.

- Yêu cầu gửi tới `api.github.com` không kèm gì về bạn hay máy Mac, ngoài những thứ mà mọi yêu cầu web đều có. Tắt **Tự kiểm tra mỗi ngày** để ngừng; mục **Kiểm tra bản mới…** trên thanh menu vẫn dùng được.
- Sau khi cập nhật, macOS có thể hỏi lại quyền Accessibility, Vị trí và Full Disk Access, vì bản phát hành chưa ký bằng Apple Developer ID.
- App cần quyền ghi vào thư mục chứa nó. Mã SHA-256 giúp phát hiện tệp tải hỏng, không chống được trường hợp tài khoản GitHub bị chiếm.
- Bản 0.2.0 trở về trước chưa có tính năng này: hãy tự tải bản kế tiếp một lần.

## Sử dụng

- Bình thường notch hiện ba vạch CPU, GPU, RAM và phần trăm CPU ở bên trái; bên phải là pin, kèm trạng thái Claude hoặc Hermes khi có phiên.
- Rê chuột vào notch để mở bảng đầy đủ: mạng, Focus và pin nằm hai bên notch, dưới là các phiên Claude, Hermes và lịch sử CPU, GPU, RAM. Muốn bảng luôn mở, chọn **Mở bảng theo dõi** ở thanh menu.
- Bấm vào thông báo hoặc phiên để quay lại đúng cuộc trò chuyện trong app Claude hoặc Hermes. Phiên chạy trong terminal hay trình soạn thảo thì app đó được đưa ra trước, chưa chọn đúng tab.
- Rê chuột lên thông báo để giữ nó lại; bấm dấu × để đóng mà không mở.

<img src="docs/images/compact.png" width="760" alt="Notch thu gọn khi rảnh, khi Claude chạy, khi Hermes chạy và khi Claude chờ bạn">

<details>
<summary>Cửa sổ Cài đặt</summary>

<img src="docs/images/settings.png" width="460" alt="Toàn bộ mục trong cửa sổ Cài đặt">

</details>

## Mạng

<img src="docs/images/network.png" width="760" alt="Tab Mạng: Wi-Fi có Internet, công tắc Wi-Fi và VPN, hồ sơ mạng, tốc độ tải xuống và tải lên, địa chỉ IP, router, DNS">

- Mở tab **Mạng**, hoặc bấm vào biểu tượng mạng bên trái notch, để xem cổng đang dùng, VPN, tốc độ, IP, router và DNS.
- Notch báo khi mất mạng, đổi giữa Wi-Fi và mạng dây, bật hoặc tắt VPN. Mất mạng thì có biểu tượng đỏ ở notch cho tới khi nối lại.

<img src="docs/images/network-hud.png" width="760" alt="Notch báo mất mạng, đổi sang Wi-Fi, Wi-Fi cần đăng nhập, không có Internet, bật VPN, và biểu tượng đỏ khi đang mất mạng">

- Bật **Kiểm tra có Internet thật không** trong Cài đặt để biết thêm khi Wi-Fi đòi đăng nhập hoặc không ra được Internet. Mặc định tắt, vì khi bật app tải một trang nhỏ từ `captive.apple.com` mỗi 5 phút và mỗi lần đổi mạng (khoảng 20 giây một lần khi mạng có vấn đề).

<img src="docs/images/network-states.png" width="760" alt="Tab Mạng khi Wi-Fi đòi đăng nhập, có nút Đăng nhập, và khi mất mạng">

- **VPN:** công tắc cho mọi VPN có trong Cài đặt hệ thống, kể cả của app khác như Tailscale.
- **Wi-Fi:** bật, tắt, quét và chọn mạng. macOS chỉ cho xem tên Wi-Fi khi app có quyền Vị trí; app hỏi quyền này khi bạn bấm **Chọn mạng** lần đầu và không đọc vị trí. Mật khẩu đưa thẳng cho macOS, app không lưu.

<img src="docs/images/network-wifi.png" width="760" alt="Danh sách Wi-Fi: mạng đang dùng, mạng đã lưu, mạng mở và mạng có khoá">

- **Hồ sơ mạng:** tạo trong Cài đặt để đổi nhanh IP và DNS, ví dụ giữa nhà và công ty. App lưu cấu hình cũ trước khi đổi, thử lại Internet bằng `captive.apple.com`, và tự trả lại như cũ nếu mất mạng hoặc app bị tắt giữa chừng.
- **Chạy lệnh khi mạng đổi** (mặc định tắt): chạy lần lượt các tệp thực thi trong `~/Library/Application Support/LappgNotch/network.d`, mỗi tệp tối đa 30 giây. Tham số 1 là cổng, tham số 2 là `up`, `down`, `vpn-up`, `vpn-down` hoặc `connectivity-change`; biến môi trường có `CONNECTIVITY_STATE`, `DEVICE_IP_IFACE`, `IP4_ADDRESS`, `IP4_GATEWAY`, `CONNECTION_ID`. Tệp mà người khác sửa được thì không chạy.

<img src="docs/images/network-profiles.png" width="760" alt="Cài đặt: danh sách hồ sơ mạng, chạy lệnh khi mạng đổi, và cửa sổ sửa hồ sơ với IP, router, DNS">

## HUD

<img src="docs/images/hud.png" width="760" alt="HUD âm lượng, tắt tiếng, độ sáng, cắm sạc, rút sạc và pin yếu">

Khi bạn chỉnh âm lượng hoặc độ sáng, cắm hoặc rút sạc, hay pin tụt xuống 20% và 10%, notch hiện mức mới trong chốc lát. Mỗi loại có công tắc riêng trong **Cài đặt…**.

- Mặc định HUD của macOS vẫn hiện song song. Bật **Thay HUD của macOS** để app tự xử lý phím âm lượng và độ sáng; việc này cần quyền Accessibility. ⇧⌥ vẫn chỉnh nấc nhỏ, ⌥ vẫn mở Cài đặt hệ thống.
- Độ sáng chỉ theo dõi màn hình trong của máy, qua framework riêng `DisplayServices` của Apple, nên có thể hỏng ở phiên bản macOS sau. Thay đổi nhỏ dần do cảm biến ánh sáng được bỏ qua.
- Thiết bị không cho chỉnh âm bằng phần mềm (như nhiều màn hình HDMI) không có HUD âm lượng.

## Thông báo của mọi app

Bật **Cài đặt…** → **Thay thông báo của macOS** để thông báo của Mail, Messages, Zalo… hiện ở notch thay cho banner ở góc màn hình. Mặc định tắt, cần quyền Accessibility.

- App đọc banner, hiện ở notch rồi dời banner ra ngoài màn hình chứ không đóng, nên thông báo vẫn vào Trung tâm thông báo. Nội dung không ghi ra đĩa và không gửi đi đâu.
- Tab **Thông báo** trên bảng ở notch giữ 100 thông báo gần nhất, gồm cả của Claude và Hermes: app, giờ, tiêu đề và nội dung. Lịch sử chỉ nằm trong bộ nhớ, thoát app là mất.
- Bấm vào thông báo để mở đúng chỗ như bấm banner. Banner đã hết hạn (khoảng 5 giây) thì chỉ mở app.
- App bị tắt thông báo hoặc bị Focus chặn thì không có banner, nên notch cũng im lặng.
- Thông báo kiểu cố định (như lời nhắc lịch) hiện ở notch 12 giây rồi trả về góc màn hình, để không bị lỡ.
- Banner của chính app Claude và Hermes được để nguyên, vì notch đã có thông báo riêng cho chúng.

<img src="docs/images/history.png" width="760" alt="Tab Thông báo: lịch sử thông báo của Hermes, Claude, Mail và Calendar">

macOS không có API chính thức cho việc này. Nếu phiên bản sau đổi cấu trúc banner, app sẽ để banner hiện như bình thường.

## Khay tệp

<img src="docs/images/music-shelf.png" width="760" alt="Bảng có thẻ điều khiển nhạc và khay chứa hai tệp">

Kéo tệp từ Finder tới notch, bảng tự mở để bạn thả vào khay. Từ khay, kéo tệp sang app khác, bấm đúp để mở, hoặc gửi qua AirDrop. Khay chỉ giữ lối tắt: dọn khay không xoá tệp gốc. Có thể thêm bằng lệnh `open -a LappgNotch <tệp>`.

## Nhạc

Bảng hiện bài đang phát từ Music hoặc Spotify, kèm nút lùi, phát/dừng, tới. App chỉ biết bài hát từ lần đổi bài hay phát/dừng đầu tiên sau khi mở. Nhạc trong trình duyệt không hiện.

## Thông báo từ Claude Code

<img src="docs/images/alerts.png" width="760" alt="Sáu thông báo: cần cấp quyền, xong lượt, xong task, dừng vì lỗi, Hermes xin duyệt lệnh, Hermes có câu hỏi">

Mở **Cài đặt…** từ thanh menu rồi bấm **Kết nối**. App thêm hook vào `~/.claude/settings.json`, giữ nguyên hook khác và tạo bản sao lưu `settings.json.lappgnotch-<thời gian>.bak`. Tệp được ghi lại với các khoá xếp theo bảng chữ cái. **Ngắt kết nối** chỉ gỡ hook của app.

| Thông báo | Sự kiện hook |
| --- | --- |
| Claude cần cấp quyền, có câu hỏi hoặc chờ bạn | `PermissionRequest`, `Notification` |
| Claude đã xong, kèm thời gian và câu trả lời rút gọn | `Stop` |
| Xong task 2/5 | `TaskCreated`, `TaskCompleted` |
| Claude dừng vì lỗi | `StopFailure` |

Hook chuyển JSON qua Unix socket `~/Library/Application Support/LappgNotch/hook.sock`, chỉ tài khoản của bạn truy cập được. App không mở cổng mạng, không gửi dữ liệu ra ngoài và không lưu nội dung phiên. App không chạy thì hook thoát ngay, không cản Claude.

Phiên trên VM hay server: xem [Máy khác qua SSH](#máy-khác-qua-ssh). Phiên trên cloud của Claude không hiện.

## Thông báo từ Hermes Agent

Mở **Cài đặt…** → **Hermes Agent** → **Kết nối**. App chép một plugin nhỏ vào `~/.hermes/plugins/lappgnotch` rồi chạy `hermes plugins enable lappgnotch`, nên chính Hermes sửa `config.yaml`. **Ngắt kết nối** chạy `hermes plugins remove lappgnotch`.

| Thông báo | Hook của Hermes |
| --- | --- |
| Hermes cần cấp quyền, có câu hỏi hoặc cần mật khẩu | `on_human_input_request`, `on_session_prompt` |
| Hermes đã xong, kèm thời gian và câu trả lời rút gọn | `post_llm_call`, `on_session_end` |
| Xong task 2/5 | `post_tool_call` của công cụ `todo_list` |
| Hermes dừng vì lỗi | `on_session_end` |

Plugin chỉ quan sát, dùng chung socket với hook Claude và bỏ qua mọi lỗi, nên app không chạy thì Hermes vẫn bình thường. Subagent không hiện thành phiên riêng. Chỉ hỗ trợ profile mặc định ở `~/.hermes`. Đã thử với Hermes Agent 1.0.8.

## Máy khác qua SSH

<img src="docs/images/remote.png" width="760" alt="Phiên Claude trên dev-vm và phiên Hermes trên gpu-server hiện ở notch, kèm thông báo xin quyền từ dev-vm">

Claude Code và Hermes chạy trên VM hay server cũng báo về notch, kèm tên máy. Mở **Cài đặt…** → **Máy khác qua SSH**, nhập địa chỉ như sau lệnh `ssh` (tên trong `~/.ssh/config`, `user@host` hoặc `ssh://user@host:port`) rồi bấm **Kết nối**.

Cần có:

- Đăng nhập được bằng khoá SSH hoặc ssh-agent; app không hỏi mật khẩu. Máy mới thì chạy `ssh` tới đó một lần trong Terminal để xác nhận khoá máy.
- Trên máy đó có `python3` hoặc `perl`, và sshd cho chuyển tiếp socket (mặc định là có).

App làm gì:

- Trên máy kia, app thêm hook vào `~/.claude/settings.json` (có sao lưu cạnh tệp), đặt script `~/.lappgnotch/hook`, và cài plugin Hermes nếu có Hermes. **Ngắt kết nối** gỡ những thứ này, trừ khi còn máy Mac khác đang dùng chung.
- App giữ một kết nối `ssh -R` chuyển socket `~/.lappgnotch/<id>.sock` về máy Mac. Không mở cổng mạng. Rớt mạng hay máy ngủ dậy thì tự nối lại; sự kiện trong lúc rớt sẽ mất.

Giới hạn:

- Bấm vào thông báo từ máy khác chỉ đóng thông báo, trừ khi phiên đó mở từ app Claude trên máy Mac này.
- Claude Code hay Hermes chạy trong container trên máy đó không thấy được hook. Hermes chỉ hỗ trợ profile mặc định.
- `LocalForward` khai trong `~/.ssh/config` cho máy đó cũng được kết nối này mở.

## Bản Windows 11

<img src="docs/images/windows.png" width="760" alt="Bản Windows: bảng Tổng quan, lịch sử thông báo và tab Mạng mở từ thanh tác vụ">

Thanh nhỏ trên thanh tác vụ hiện CPU, GPU, RAM và tiến độ của Claude Code, Hermes; bấm vào để mở bảng. Bản này cũng có lịch sử thông báo của mọi app và tab Mạng với VPN, Wi-Fi, hồ sơ mạng. Đây là bản thử, xem cách cài và giới hạn ở [windows/README.vi.md](windows/README.vi.md).

Bản tải sẵn cho macOS và Windows có ở [Releases](https://github.com/phamlap2808/LappgNotch/releases).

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

Chữ trong app viết cả hai ngôn ngữ cạnh nhau bằng `tr("Tiếng Việt", "English")`. Đặt `LAPPG_LANG=vi` hoặc `LAPPG_LANG=en` để chọn ngôn ngữ khi test.

Thử cài/gỡ plugin với Hermes thật trong thư mục tạm:

```bash
LAPPG_HERMES_HOME=/tmp/hermes-thu swift test --filter HermesInstallTests
```

Thử toàn bộ đường SSH với một máy thật (cài hook, nối, chờ sự kiện, rồi gỡ):

```bash
LAPPG_SSH_HOST=my-vm LAPPG_SSH_SECONDS=30 swift test --filter RemoteLiveTests
```

`Sources/LappgCore` chứa phần đo và xử lý sự kiện, `Sources/LappgNotch` chứa giao diện.

## Giấy phép

[GNU GPL v3](LICENSE) trở lên. Thành phần bên thứ ba: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Khay tệp, điều khiển nhạc, thay HUD và ẩn khi toàn màn hình lấy ý tưởng từ [boring.notch](https://github.com/TheBoredTeam/boring.notch) (GPL v3).

Phần mạng lấy ý tưởng từ [NetworkManager](https://github.com/NetworkManager/NetworkManager) (cổng chính, mức kết nối, sự kiện khi mạng đổi); mã viết riêng, không dùng mã của dự án đó.
