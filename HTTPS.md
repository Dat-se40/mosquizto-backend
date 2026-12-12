# HTTPS cho your-domain.example (máy cá nhân + Docker Compose)

Luồng HTTPS: client → router WAN TCP 443 → máy Docker TCP 18443 → Nginx TLS 443 → app HTTP 8080. Chứng chỉ Let’s Encrypt xác thực hostname và được Android tin cậy qua chuỗi CA. Backend tiếp tục chạy HTTP nội bộ.

## Chuẩn bị mạng

- Record A `your-domain.example` trỏ tới public IPv4 hiện tại của router. Nếu có AAAA, IPv6 cũng phải phục vụ đúng domain; không thêm AAAA nếu chưa triển khai IPv6.
- Đặt DHCP reservation để máy Docker giữ IP LAN `192.168.1.100` (cập nhật hướng dẫn/rule nếu đổi IP).
- Router cần hai rule TCP: **WAN 80 → LAN 192.168.1.100:18080**, **WAN 443 → LAN 192.168.1.100:18443**. HTTP-01 của Let’s Encrypt bắt buộc nhận từ Internet ở cổng 80; không thể thay bằng URL public có `:18080`.
- Firewall trên máy cần cho phép cổng host 18080 và 18443. Giữ firewall bật, chỉ mở các cổng cần dùng.
- Trong `.env`: `DOMAIN=your-domain.example`, `NGINX_HTTP_PORT=18080`, `NGINX_HTTPS_PORT=18443`, `WS_CONNECT_ENDPOINT=/ws-connection`. File này không commit.

## 1. Chuẩn bị HTTP để xác minh domain

Từ thư mục gốc BE, trong PowerShell:

```powershell
$base = @('-f','docker-compose.yml','-f','compose.nginx.yml','-f','compose.certbot.yml')
$tls = $base + @('-f','compose.https.yml')
docker compose @base config --quiet
docker compose @base up -d nginx
docker compose @base exec -T nginx nginx -t
```

`compose.certbot.yml` tạo volume webroot dùng chung cho Nginx và Certbot. Nginx phục vụ đường dẫn `/.well-known/acme-challenge/` từ volume đó. Volume `letsencrypt` giữ account, private key và chứng chỉ; nginx chỉ mount read-only. Không xóa volume bằng `down -v`, không commit hoặc upload private key.

## 2. Thử xác minh rồi cấp chứng chỉ

Thay email ví dụ bằng email của người quản lý chứng chỉ. Các lệnh `--agree-tos` đồng ý điều khoản dịch vụ Let’s Encrypt.

```powershell
docker compose @base run --rm --no-deps certbot certonly --webroot -w /var/www/certbot -d your-domain.example --email your-email@example.com --agree-tos --non-interactive --dry-run
# Chỉ tiếp tục khi dry-run thành công.
docker compose @base run --rm --no-deps certbot certonly --webroot -w /var/www/certbot -d your-domain.example --email your-email@example.com --agree-tos --non-interactive
```

Nếu báo `Timeout during connect`, kiểm tra WAN 80, firewall, public IPv4 và DNS. Không retry liên tục lên production khi chưa sửa nguyên nhân. Chỉ bật overlay HTTPS sau khi có `/etc/letsencrypt/live/your-domain.example/fullchain.pem` và `privkey.pem` trong volume.

## 3. Bật HTTPS

```powershell
docker compose @tls config --quiet
docker compose @tls up -d
docker compose @tls exec -T nginx nginx -t
docker compose @tls ps
```

`compose.https.yml` chọn `nginx/https.conf`, mở host 18443 và đặt `SERVER_URL=https://your-domain.example/` cho app. Nó ưu tiên hơn `PUBLIC_API_URL` trong cấu hình HTTP. Các đường dẫn API vẫn giữ nguyên. HTTP chuyển sang HTTPS trừ đường dẫn ACME; URL HTTPS public không ghi port vì router nhận ở 443.

Thử từ 4G/5G:

```text
https://your-domain.example/v3/api-docs
wss://your-domain.example/ws-connection
```

WebSocket cần STOMP CONNECT với Bearer token rồi SUBSCRIBE `/user/queue/notifications`. TLS/HTTP 200 chưa chứng minh login hoặc nhận sự kiện hoạt động. Kiểm tra HTTPS với xác minh chứng chỉ bật, không dùng `-k` hoặc tắt SSL verification để coi là thành công.

Kiểm tra local vẫn giữ đúng hostname chứng chỉ:

```powershell
curl.exe --resolve your-domain.example:18443:127.0.0.1 https://your-domain.example:18443/v3/api-docs
```

Sau khi HTTPS/WSS hoạt động, GitHub Actions Variables FE:

```dotenv
RELEASE_API_URL=https://your-domain.example/
RELEASE_WS_URL=wss://your-domain.example/ws-connection
```

## Gia hạn và vận hành

Overlay HTTPS chạy `certbot-renew` kiểm tra gia hạn mỗi 12 giờ; Nginx reload cấu hình/chứng chỉ mỗi giờ. Giữ cổng 80 public và volume ACME để HTTP-01 tiếp tục hoạt động. Gia hạn không thể chạy khi máy/Docker tắt hoặc DNS trỏ sai public IPv4.

```powershell
docker compose @tls logs --tail=100 certbot-renew
docker compose @tls run --rm --no-deps certbot certificates
# Thử gia hạn (có thể đụng lock nếu service renew đang chạy một đợt).
docker compose @tls run --rm --no-deps certbot renew --dry-run --no-random-sleep-on-renew
```

Sau khi thay đổi cấu hình, luôn dùng đủ bốn file khi vận hành HTTPS. Lệnh chỉ có Compose HTTP sẽ đưa Nginx về cấu hình HTTP. Nếu cần quay lại HTTP có chủ đích:

```powershell
docker compose @tls stop certbot-renew
docker compose @base up -d nginx app
```

Không có thay đổi AWS hoặc GitOps/EKS trong cấu hình thử nghiệm này. Máy cá nhân, IP nhà mạng và router vẫn là điều kiện để người ngoài truy cập được.

Tài liệu: [Let’s Encrypt HTTP-01](https://letsencrypt.org/docs/challenge-types/#http-01-challenge), [Certbot](https://eff-certbot.readthedocs.io/en/stable/using.html), [Nginx HTTPS](https://nginx.org/en/docs/http/configuring_https_servers.html).

## Validation checklist

- Configure DOMAIN in local .env; all your-domain.example hostnames and 192.168.1.100 LAN addresses in this guide are examples. Use your own domain and Docker host LAN IP.
- nginx/default.conf and nginx/https.conf are templates. Compose passes DOMAIN to Nginx, which renders the selected template at container startup; only DOMAIN is substituted, preserving Nginx variables such as $host and $request_uri.
- Run Compose config --quiet, HTTP-01 staging validation, production issuance, nginx -t, trusted HTTPS API checks, WSS Upgrade, and a renewal dry-run.
- Test STOMP authentication, notification delivery and Android behavior separately. TLS success alone does not verify those flows.
- This guide does not publish a specific user's domain, IP address, certificate status or login credentials.
