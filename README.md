# Mosquizto Backend

> Optional HTTPS setup: [HTTPS.md](HTTPS.md). Use all four Compose files for TLS; plain docker compose up does not enable it.

Backend Java/Spring Boot của Mosquizto. Các bước bên dưới dành cho việc build và chạy ứng dụng trên máy hoặc bằng Docker Compose.

WebSocket notification nhiều instance dùng Redis Pub/Sub; xem [cấu hình, client contract và kiểm thử](docs/websocket-redis.md).

Nếu đang làm phần CI/DevSecOps, bắt đầu từ [hướng dẫn chạy scan và đọc report](security/README.md). [Policy security gate](security/POLICY.md) giải thích vì sao pipeline cho đi tiếp hoặc dừng; [luồng Jenkins và GitOps](docs/pipeline-flow.md) mô tả cách ghép các bước đó vào CI/CD.

Giới thiệu tính năng, API và cấu trúc code: [OVERVIEW.md](OVERVIEW.md).

## 1. Công cụ cần chuẩn bị

- **JDK 17**. JDK 21 hoặc 25 build fail vì Lombok của Spring Boot 3.2.4 không sinh getter/`builder()`.
- Không cần cài Maven riêng. Project có `mvnw` và `mvnw.cmd`. Lần chạy đầu wrapper tự tải Maven.
- Docker Desktop nếu chạy service hoặc cả app bằng container.
- Internet lần đầu để Maven tải dependency. Model ONNX tải qua `--prepare-model` hoặc khi build image với `INCLUDE_EMBEDDING_MODEL=true`.

## 2. Cài JDK 17

### 2.1. Kiểm tra

```powershell
java -version
```

| Kết quả | Việc cần làm |
| --- | --- |
| Không nhận lệnh `java` | Máy chưa có JDK. Cài theo mục 2.2. |
| Bản 17 | Sang mục 3. |
| Bản khác, ví dụ 21 hoặc 25 | Cài thêm JDK 17, rồi trỏ terminal theo mục 2.3. Không cần gỡ JDK đang có. |

### 2.2. Cài trên Windows

Dùng Eclipse Temurin 17.

**Cách 1: winget**

```powershell
winget install --id EclipseAdoptium.Temurin.17.JDK -e --accept-source-agreements --accept-package-agreements
```

Đóng terminal, mở terminal mới, chạy `java -version`. Phải thấy bản 17.

JDK thường nằm tại `C:\Program Files\Eclipse Adoptium\jdk-17.0.xx-hotspot`. Kiểm tra tên thư mục:

```powershell
Get-ChildItem "C:\Program Files\Eclipse Adoptium"
```

Nếu `winget` lỗi nguồn (`Data required by the source is missing`, `No packages were found`), dùng cách 2.

**Cách 2: tải zip, không cần winget**

```powershell
$destRoot = Join-Path $env:LOCALAPPDATA "Programs"
New-Item -ItemType Directory -Force -Path $destRoot | Out-Null
$zip = Join-Path $env:TEMP "temurin17-jdk.zip"
Invoke-WebRequest -Uri "https://api.adoptium.net/v3/binary/latest/17/ga/windows/x64/jdk/hotspot/normal/eclipse?project=jdk" -OutFile $zip
Expand-Archive -Path $zip -DestinationPath $destRoot -Force
Get-ChildItem $destRoot -Directory | Where-Object { $_.Name -like "jdk-17*" }
```

Dòng in ra là thư mục JDK, dạng `C:\Users\<ten-user>\AppData\Local\Programs\jdk-17.0.xx+x`. Zip khoảng 180 MB, lệnh có thể chạy vài phút và không in tiến trình.

Có thể tải tay file Windows x64 JDK `.zip` tại [https://adoptium.net/temurin/releases/?version=17](https://adoptium.net/temurin/releases/?version=17), giải nén, rồi lấy thư mục có `bin\java.exe`.

**macOS**

```bash
brew install --cask temurin@17
export JAVA_HOME=$(/usr/libexec/java_home -v 17)
export PATH="$JAVA_HOME/bin:$PATH"
java -version
```

**Ubuntu/Debian**

```bash
sudo apt update
sudo apt install -y openjdk-17-jdk
export JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64
export PATH="$JAVA_HOME/bin:$PATH"
java -version
```

`export` chỉ có hiệu lực ở terminal hiện tại. Muốn giữ, thêm hai dòng đó vào `~/.bashrc` hoặc `~/.zshrc`.

### 2.3. Trỏ terminal vào JDK 17

Làm trong mỗi terminal mới nếu `java -version` chưa ra 17. Bước này không đổi Java mặc định của máy.

```powershell
$env:JAVA_HOME = "C:\Users\<ten-user>\AppData\Local\Programs\jdk-17.0.xx+x"
$env:Path = "$env:JAVA_HOME\bin;" + $env:Path
java -version
```

Nếu cài bằng winget, đường dẫn thường là `C:\Program Files\Eclipse Adoptium\jdk-17.0.xx-hotspot`.

Chỉ chạy `.\mvnw.cmd` sau khi `java -version` in bản **17**. Wrapper đọc `JAVA_HOME`. Biến này trống thì Maven dùng `java` trên `PATH`.

## 3. Cấu hình

Từ thư mục gốc project:

```powershell
Copy-Item .env.example .env
```

```bash
cp .env.example .env
```

| Biến | Bắt buộc | Mô tả |
| --- | --- | --- |
| `DB_NAME` | Có | Tên database PostgreSQL |
| `DB_USER` | Có | User PostgreSQL |
| `DB_PASSWORD` | Có | Password PostgreSQL |
| `REDIS_HOST` | Có | `redis` khi app chạy trong Compose. `localhost` khi app chạy trên máy |
| `REDIS_PORT` | Có | Mặc định `6379` |
| `APP_MAIL_PROVIDER` | Có | `smtp` hoặc `sendgrid` |
| `MAIL_ADDRESS` | Có | Email gửi đi |
| `MAIL_USERNAME` | Có | Username SMTP |
| `MAIL_PASSWORD` | Có | Password SMTP hoặc Gmail App Password |
| `MAIL_FROM` | Nên có | Email hiển thị ở người gửi |
| `MAIL_NAME` | Nên có | Tên người gửi, ví dụ `Mosquizto Support` |
| `SEND_GRID` | Khi dùng SendGrid | API key SendGrid |
| `JWT_ACCESS_KEY` | Có | Secret access token |
| `JWT_REFRESH_KEY` | Có | Secret refresh token |
| `JWT_RESET_KEY` | Có | Secret reset password token |
| `GOOGLE_CLIENT_ID` | Khi dùng Google login | Client ID từ Google Console |
| `MEILI_MASTER_KEY` | Có | Master key Meilisearch |
| `MEILI_SEARCH_HOST` | Có | `http://meilisearch:7700` trong Compose, `http://localhost:7700` khi app chạy trên máy |
| `VPS_IP` | Khi chạy Docker | Dùng để tạo `SERVER_URL`. Local để `localhost` |
| `SERVER_NAME` | Nên có | Tên server trên Swagger |
| `WS_MESSAGE_TIME_OUT` | Có | Timeout WebSocket message |
| `WS_CONNECT_ENDPOINT` | Có | Mặc định `/ws-connection` |
| `CLOUDINARY_NAME` | Khi upload media | Cloudinary cloud name |
| `CLOUDINARY_API_KEY` | Khi upload media | Cloudinary API key |
| `CLOUDINARY_API_SECRET` | Khi upload media | Cloudinary API secret |
| `INCLUDE_EMBEDDING_MODEL` | Không | `true` thì image build kèm model ONNX. Mặc định bỏ qua |

Sinh secret, mỗi biến một giá trị:

```bash
openssl rand -base64 48
```

Dùng cho `JWT_ACCESS_KEY`, `JWT_REFRESH_KEY`, `JWT_RESET_KEY`, `MEILI_MASTER_KEY`.

Gmail cần App Password, không dùng mật khẩu đăng nhập thường: [https://myaccount.google.com/apppasswords](https://myaccount.google.com/apppasswords).

## 4. Deploy bằng Docker Compose

Compose dựng `postgres`, `redis`, `meilisearch`, `qdrant` và `app`. App đọc biến từ `.env`. Flyway migrate PostgreSQL lúc app start.

Build Compose mặc định không tải model ONNX. Khi cần thử recommendation, bật model theo hướng dẫn bên dưới. Jenkins build image cho EKS có bật model này.

```bash
docker compose up -d --build
```

Kiểm tra:

```bash
docker compose ps
docker compose logs -f app
```

- Swagger: [http://localhost:8080/swagger-ui/index.html](http://localhost:8080/swagger-ui/index.html)
- OpenAPI: [http://localhost:8080/v3/api-docs](http://localhost:8080/v3/api-docs)
- Meilisearch: [http://localhost:7700](http://localhost:7700)
- Qdrant: [http://localhost:6333](http://localhost:6333)

`docker-compose.yml` đặt `SERVER_URL` thành `http://${VPS_IP}:8080/`. Deploy thật thì `VPS_IP` phải là IP hoặc domain public.

Bật recommendation trong image:

```bash
INCLUDE_EMBEDDING_MODEL=true docker compose up -d --build
```

```powershell
$env:INCLUDE_EMBEDDING_MODEL = "true"
docker compose up -d --build
```

Thiếu model thì server vẫn lên ở chế độ degraded. Thao tác embedding báo lỗi và không ghi vector giả.

Dừng:

```bash
docker compose down
```

Xóa luôn volume dữ liệu:

```bash
docker compose down -v
```

Khởi động lại riêng app:

```bash
docker compose restart app
```

## 4.1. Test HTTP qua Nginx / your-domain.example

File `compose.nginx.yml` ghép với Compose gốc, yêu cầu Docker Compose **2.24.4 trở lên**. Nginx proxy REST/WebSocket đến `app:8080`. Chỉ Nginx publish cổng host; backend và các dịch vụ dữ liệu ở trong Docker network. Compose gốc vẫn chạy độc lập được.

Chuẩn bị `.env` theo mục 3. Hai biến bổ sung (có mặc định):

```dotenv
DOMAIN=your-domain.example
PUBLIC_API_URL=http://your-domain.example/
NGINX_HTTP_PORT=80
```

`PUBLIC_API_URL` được đưa vào `SERVER_URL` để tạo URL Swagger/link xác nhận tài khoản; cần dấu `/` cuối. Đặt `WS_CONNECT_ENDPOINT=/ws-connection` để khớp app Android. Nginx giữ nguyên đường dẫn, hỗ trợ WebSocket Upgrade và cho upload tối đa 50 MiB.

```bash
# Kiểm tra mà không in cấu hình chứa secrets từ .env.
docker compose -f docker-compose.yml -f compose.nginx.yml config --quiet
docker compose -f docker-compose.yml -f compose.nginx.yml build app
docker compose -f docker-compose.yml -f compose.nginx.yml pull nginx
docker compose -f docker-compose.yml -f compose.nginx.yml up -d
docker compose -f docker-compose.yml -f compose.nginx.yml ps
docker compose -f docker-compose.yml -f compose.nginx.yml exec nginx nginx -t
```

Nginx có thể trả 502 trong khi Spring Boot khởi động. Kiểm tra bằng `docker compose -f docker-compose.yml -f compose.nginx.yml logs --tail=100 app nginx`. Các lệnh dùng cùng Compose project/container names và volume với file gốc: không chạy hai stack song song. Đổi sang file ghép có thể recreate container; không dùng `down -v` nếu cần giữ dữ liệu.

Test local bằng Postman:

```http
GET http://localhost/v3/api-docs
```

Có thể thêm header `Host: your-domain.example` để thử hostname local. Nếu cổng 80 bận, đặt `NGINX_HTTP_PORT=18080`, `PUBLIC_API_URL=http://localhost:18080/` và test `http://localhost:18080/v3/api-docs`.

Test từ Internet cần DNS `your-domain.example` trỏ đúng IP public máy chạy stack và firewall/security group cho phép TCP 80; nếu sau router thì cần port forwarding. Domain không tự expose Docker trên laptop.

```http
GET http://your-domain.example/v3/api-docs
POST http://your-domain.example/auth/login
```

Login dùng JSON theo schema Swagger và tài khoản thử nghiệm. WebSocket native dùng `ws://your-domain.example/ws-connection`; sau handshake phải gửi STOMP CONNECT với header `Authorization: Bearer <access-token>`, rồi SUBSCRIBE `/user/queue/notifications`. Handshake thành công chưa chứng minh xác thực STOMP hoặc nhận thông báo thành công.

Đây là cấu hình **HTTP để test, chưa có HTTPS/chứng chỉ**. HTTP không mã hóa mật khẩu/token; chỉ dùng dữ liệu thử nghiệm. APK release Android hiện yêu cầu HTTPS/WSS; thử HTTP từ app cần dùng debug với endpoint phù hợp. Trước khi phân phối release, thêm TLS rồi đổi public URL sang HTTPS và WebSocket sang WSS.

Dừng stack, giữ volume:

```bash
docker compose -f docker-compose.yml -f compose.nginx.yml down
```


## 5. Build và chạy app trên máy

Các service (`postgres`, `redis`, `meilisearch`, `qdrant`) có thể để trong Docker. App trên máy không tự đọc `.env`, và hostname trong `.env` kiểu `redis` / `meilisearch` không phân giải được ngoài container. Phải trỏ về `localhost`.

Trước tiên `java -version` phải ra 17 (mục 2.3).

Model hiện được đọc từ filesystem theo revision/checksum, không còn từ src/main/resources/models. Sau khi build JAR, đặt EMBEDDING_MODEL_DIR rồi chạy java -jar target/mosquizto-api-0.0.1-SNAPSHOT.jar --prepare-model.

Build:

```powershell
.\mvnw.cmd clean package -DskipTests -B
```

```bash
./mvnw clean package -DskipTests -B
```

`-DskipTests` bỏ qua lúc chạy test. Maven vẫn compile test.

Chạy jar, sau khi đã set `JAVA_HOME` ở mục 2.3. Đoạn dưới đọc `.env` rồi đổi host sang localhost:

```powershell
Get-Content .env | ForEach-Object {
  if ($_ -match '^\s*#' -or $_ -notmatch '=') { return }
  $name, $value = $_.Split('=', 2)
  Set-Item -Path "Env:$($name.Trim())" -Value $value.Trim()
}
$env:SPRING_DATASOURCE_URL = "jdbc:postgresql://localhost:5432/${env:DB_NAME}?options=-c%20timezone=Asia/Ho_Chi_Minh"
$env:SPRING_DATASOURCE_USERNAME = $env:DB_USER
$env:SPRING_DATASOURCE_PASSWORD = $env:DB_PASSWORD
$env:SPRING_MAIL_ADDRESS = $env:MAIL_ADDRESS
$env:SPRING_MAIL_USERNAME = $env:MAIL_USERNAME
$env:SPRING_MAIL_PASSWORD = $env:MAIL_PASSWORD
$env:REDIS_HOST = "localhost"
$env:MEILI_SEARCH_HOST = "http://localhost:7700"
$env:QDRANT_HOST = "localhost"
$env:QDRANT_PORT = "6334"
$env:SERVER_URL = "http://localhost:8080/"
if (-not $env:SERVER_NAME) { $env:SERVER_NAME = "local" }

java -jar target\mosquizto-api-0.0.1-SNAPSHOT.jar
```

Hoặc để Maven tự build và chạy, với cùng các biến môi trường ở trên:

```powershell
.\mvnw.cmd spring-boot:run
```

Test (H2 in-memory, Flyway tắt, không cần Docker):

```powershell
.\mvnw.cmd test
```

## 6. Sự cố thường gặp

**`cannot find symbol` cho `builder()`, `getId()`, `getUsername()`**

Terminal đang dùng JDK khác 17. `java -version` và `.\mvnw.cmd -version` phải cùng báo Java 17. Nếu không, làm lại mục 2.2 và 2.3.

**Recommendation không tạo vector**

Kiểm tra EMBEDDING_MODEL_DIR, revision/checksum và log khởi tạo. Với PVC, chạy bước prepare-model trước, sau đó restart backend. Thiếu model hoặc model lỗi sẽ chặn vector writes.

**Không gửi được email Gmail**

`MAIL_PASSWORD` phải là App Password, không phải mật khẩu Gmail.

**Swagger hiện server URL sai**

Kiểm tra `VPS_IP`, `SERVER_URL`, `SERVER_NAME`.

**Tìm kiếm hoặc recommendation không nối được service**

Kiểm tra `MEILI_SEARCH_HOST`, `MEILI_MASTER_KEY`, `QDRANT_HOST`, `QDRANT_PORT`, và container `meilisearch` / `qdrant` đã chạy. App trên máy phải dùng `localhost`, không dùng tên service Docker.

## 7. Kiểm tra bảo mật trước khi phát hành

Backend dùng Dependency-Check để tìm lỗ hổng đã biết trong thư viện Maven và Trivy để kiểm tra image Docker. Sau khi scan, security gate đọc report và quyết định pipeline có được push image/cập nhật GitOps hay không.

Lần đầu làm phần này, làm theo [security/README.md](security/README.md): chạy một scanner, mở report, rồi xem `gate-summary.json` để hiểu kết quả. Có thể đánh giá lại report đã có mà không cần scan từ đầu.

Build bị gate chặn nghĩa là còn finding cần xử lý hoặc xem xét. Cách phân biệt với lỗi công cụ, ngưỡng đang dùng và bốn ngoại lệ hiện tại được giải thích trong [security/POLICY.md](security/POLICY.md).

HTTPS setup and renewal: [HTTPS.md](HTTPS.md).
