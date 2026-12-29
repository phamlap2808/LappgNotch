# LappgNotch cho Windows 11 (bản thử)

[English](README.md) · **Tiếng Việt**

Thanh nhỏ cạnh khay hệ thống hiện CPU, GPU, RAM và tiến độ của Claude Code, Hermes. Bấm vào để mở bảng.

<img src="../docs/images/windows.png" width="760" alt="Bảng Tổng quan, lịch sử thông báo và tab Mạng">

Ảnh chụp trên Windows 11 thật với dữ liệu mẫu.

## Cài

Cần [.NET 10 SDK](https://dotnet.microsoft.com/download).

```powershell
dotnet publish LappgNotch -c Release -o publish
publish\LappgNotch.exe
```

Đặt app ở chỗ cố định trước khi kết nối: hook của Claude gọi thẳng tệp `LappgNotch.exe`. Đổi chỗ thì mở lại app một lần để nó sửa hook.

App mặc định là tiếng Anh. Muốn dùng tiếng Việt, bấm phải biểu tượng ở khay hệ thống, mở **Ngôn ngữ / Language**, chọn **Tiếng Việt** rồi mở lại app.

## Cập nhật

Mỗi ngày app hỏi GitHub một lần xem có bản mới không. Muốn cập nhật, bấm phải biểu tượng ở khay hệ thống rồi chọn **Cập nhật lên bản …**: app tải về, đối chiếu mã SHA-256, thay các tệp của nó rồi mở lại. Tệp khác trong thư mục được giữ nguyên.
Tắt **Tự kiểm tra bản mới mỗi ngày** để ngừng hỏi. Bản 0.2.0 trở về trước chưa có tính năng này: hãy tự tải bản kế tiếp một lần.

## Kết nối Claude Code và Hermes

Bấm nút trong bảng, hoặc bấm phải biểu tượng ở khay hệ thống. Bấm lần nữa ở khay để ngắt.

- **Claude Code:** app thêm hook vào `%USERPROFILE%\.claude\settings.json`, sao lưu tệp trước khi sửa và giữ nguyên hook khác.
- **Hermes:** app chép plugin vào `%LOCALAPPDATA%\hermes\plugins\lappgnotch` rồi nhờ lệnh `hermes` bật.

Phiên đang mở sẵn có thể cần khởi động lại. Sự kiện đi qua named pipe mà chỉ tài khoản của bạn mở được, không ra mạng.
Trợ lý chạy trong WSL hoặc trên máy khác chưa được hỗ trợ.

## Thông báo của mọi app

Bật **Thay thông báo của Windows** ở khay hệ thống. Banner có nút riêng (cuộc gọi, báo thức) vẫn để Windows hiện.
Tab **Thông báo** giữ 100 mục gần nhất trong bộ nhớ, thoát app là mất.

## Mạng

<img src="../docs/images/windows-network.png" width="760" alt="Chọn Wi-Fi ở giao diện sáng, Wi-Fi cần đăng nhập và khi mất mạng">

Tab **Mạng** hiện cổng đang dùng, VPN, tốc độ, IP, router và DNS. Khi bạn bấm, tab này còn:

- **Bật, tắt VPN** đã cài trong Cài đặt của Windows, và Tailscale. VPN của app khác thì chưa điều khiển được.
- **Bật, tắt Wi-Fi và chọn mạng.** Windows chỉ cho xem tên mạng khi bật quyền Vị trí. App không lưu mật khẩu.
- **Đổi hồ sơ mạng** (IP và DNS, IPv4). Windows hỏi quyền quản trị mỗi lần đổi. Mất mạng thì app tự trả lại cấu hình cũ.

Lựa chọn ở khay hệ thống:

- **Báo khi mạng đổi** (mặc định bật): thanh nhỏ báo khi mất mạng, đổi giữa Wi-Fi và mạng dây, bật hoặc tắt VPN.
- **Kiểm tra có Internet thật** (mặc định tắt): biết khi Wi-Fi đòi đăng nhập hoặc không ra được Internet. Khi bật, app tải một trang nhỏ
  từ `www.msftconnecttest.com` mỗi 5 phút và mỗi lần đổi mạng, khoảng 20 giây một lần khi mạng có vấn đề.

- **Hồ sơ mạng…**: tạo, sửa, xoá hồ sơ (ảnh bên dưới).
- **Chạy lệnh khi mạng đổi** (mặc định tắt): chạy lần lượt các tệp `.cmd`, `.bat`, `.ps1`, `.exe` trong `%APPDATA%\LappgNotch\network.d`, mỗi tệp tối đa 30 giây.
  Tham số 1 là số của card mạng, tham số 2 là `up`, `down`, `vpn-up`, `vpn-down` hoặc `connectivity-change`.
  Biến môi trường: `CONNECTIVITY_STATE`, `IP4_ADDRESS`, `IP4_GATEWAY`, `CONNECTION_ID` (tên VPN).

<img src="../docs/images/windows-profiles.png" width="680" alt="Cửa sổ Hồ sơ mạng: danh sách và phần sửa IP, router, DNS">

Ý tưởng lấy từ [NetworkManager](https://github.com/NetworkManager/NetworkManager), mã viết riêng.

## Kiểm tra

`dotnet test Tests` chạy được trên mọi hệ điều hành. `LappgNotch.exe --shots thư-mục` thử trên thanh tác vụ thật; nó khởi động lại
Explorer và đổi giao diện sáng/tối, nên chỉ chạy trên máy ảo.
