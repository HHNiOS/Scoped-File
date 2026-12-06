# ScopedFilza

Trình quản lý tệp tin (File Manager) phong cách Filza dành cho iOS, hoạt động dựa trên cơ chế mở rộng quyền truy cập sandbox `worse_query`, được thiết kế với ranh giới an toàn giới hạn (**Scoped Access**).

## Tính năng chính
- **Hỗ trợ Song ngữ Toàn diện (Vietnamese & English):**
  - Chuyển đổi tức thì giữa Tiếng Việt và Tiếng Anh qua nút bấm `VI` / `EN` trên thanh điều hướng.
  - Tự động lưu cấu hình ngôn ngữ đã chọn và cập nhật toàn bộ tiêu đề, thông báo, menu, nhãn tệp.
- **Phân vùng Scope Chuẩn theo Container iOS:**
  1. `Nhóm ứng dụng dùng chung (Shared App Groups)`: `/var/mobile/Containers/Shared/AppGroup`
  2. `Dữ liệu ứng dụng (Application Data)`: `/var/mobile/Containers/Data/Application`
  3. `Dịch vụ hệ thống nội bộ (Internal Daemons)`: `/var/mobile/Containers/Data/InternalDaemon`
  4. `Phần mở rộng ứng dụng (PluginKit Plugins)`: `/var/mobile/Containers/Data/PluginKitPlugin`
  5. `Dữ liệu hệ thống (System Data - iOS 17+)`: `/var/containers/Data/System`
  6. `Nhóm cấu hình hệ thống (System Groups - iOS 17+)`: `/var/containers/Shared/SystemGroup`
  - Cho phép người dùng bổ sung các đường dẫn tùy chọn khác vào danh sách.
- **Trình duyệt tệp tin (`FileBrowserController`):**
  - Hiển thị Bundle ID / Group ID thực tế bên cạnh mã UUID của container qua `wq_container_label`.
  - Tự động chuyển đổi giữa `wq_list` và `wq_enumerate` để phát hiện container trên iOS 17+.
  - Tìm kiếm nhanh bằng tên tệp hoặc Bundle Identifier.
  - Tạo thư mục, tạo tệp văn bản mới và xóa tệp an toàn.
- **Trình xem & Chỉnh sửa (`FileViewerController`):**
  - Đọc và chỉnh sửa XML / Binary Plist (tự động chuyển đổi sang XML và mã hóa lại khi lưu).
  - Trình xem văn bản, mã nguồn, hình ảnh và mã Hex dump.
  - Xuất / Chia sẻ tệp qua bảng chia sẻ hệ thống iOS.

## Đóng gói & Tự động Build qua GitHub Actions
Dự án được cấu hình sẵn với GitHub Actions CI workflow tại `.github/workflows/build.yml`.
Mỗi khi push mã nguồn lên nhánh `main` hoặc `master`, CI sẽ tự động biên dịch bằng Clang với iOS SDK, đóng gói và ký gói `.ipa` trong Artifacts.
