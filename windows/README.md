# LappgNotch cho Windows 11 (bản thử)

Thanh nhỏ cạnh khay hệ thống hiện CPU, GPU, RAM và tiến độ của Claude Code, Hermes. Bấm vào để mở bảng.

## Cài

Cần [.NET 10 SDK](https://dotnet.microsoft.com/download).

```powershell
dotnet publish LappgNotch -c Release -o publish
publish\LappgNotch.exe
```

Đặt app ở chỗ cố định trước khi kết nối: hook của Claude gọi thẳng tệp `LappgNotch.exe`. Đổi chỗ thì mở lại app một lần để nó sửa hook.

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

Tab **Mạng** hiện cổng đang dùng, VPN, tốc độ, IP, router và DNS. App chỉ đọc trạng thái, không đổi cấu hình mạng. Hai lựa chọn ở khay hệ thống:

- **Báo khi mạng đổi** (mặc định bật): thanh nhỏ báo khi mất mạng, đổi giữa Wi-Fi và mạng dây, bật hoặc tắt VPN.
- **Kiểm tra có Internet thật** (mặc định tắt): biết khi Wi-Fi đòi đăng nhập hoặc không ra được Internet. Khi bật, app tải một trang nhỏ
  từ `www.msftconnecttest.com` mỗi 5 phút và mỗi lần đổi mạng, khoảng 20 giây một lần khi mạng có vấn đề.

Ý tưởng lấy từ [NetworkManager](https://github.com/NetworkManager/NetworkManager), mã viết riêng.

## Kiểm tra

`dotnet test Tests` chạy được trên mọi hệ điều hành. `LappgNotch.exe --shots thư-mục` thử trên thanh tác vụ thật; nó khởi động lại
Explorer và đổi giao diện sáng/tối, nên chỉ chạy trên máy ảo.
