# Luồng Jenkins CI và GitOps

Đây là hành vi trong Jenkinsfile và điều kiện cần cấu hình, không phải biên bản
đã chạy thành công trên Jenkins/AWS. Xem [hướng dẫn DevSecOps](../security/README.md)
và [policy v1](../security/POLICY.md) để chuẩn bị agent, credentials và đọc report.

## Luồng thực thi

1. Checkout revision của job vào workspace sạch, ghi nhận commit và nhánh.
2. Kiểm tra agent Linux, JDK 17, Docker, AWS CLI, Python, Trivy 0.76.2, Kustomize,
   **kubeconform** và **Checkov**.
3. Maven `clean verify -Pcoverage`; publish JUnit, tạo báo cáo JaCoCo XML và ghi metadata build/image/policy.
4. Build phát hành từ `main` chạy SonarCloud và chờ Quality Gate. Nếu phân tích lỗi, hết thời gian chờ hoặc gate không đạt, Jenkins dừng trước các bước scan và phát hành.
5. Dependency-Check xuất HTML/JSON; lỗi cập nhật dữ liệu hoặc scan dừng pipeline.
6. Docker build image Linux amd64, kèm model ONNX đã kiểm chứng bằng cơ chế Dockerfile.
7. Trivy scan đúng local image ID, xuất JSON/TXT.
8. Gate v1 xét cả hai report và archive trước phát hành. Gate lỗi/chặn thì không
   chạy Push ECR hoặc Update GitOps.
9. Chỉ nhánh main và không phải PR: login ECR, push một tag, lấy manifest digest.
10. Clone đúng nhánh GitOps, cập nhật image digest trong `$GITOPS_OVERLAY_PATH`
    bằng `kustomize edit set image`, rồi gọi `operations/check/validate-overlay.sh`
    **trong clone repo GitOps**:
    - Render overlay bằng `kustomize build` ra thư mục report ngoài repo GitOps.
    - Kiểm tra manifest sau render thực sự chứa đúng `<registry>/<repository>@sha256:<digest>`
      (phát hiện sớm trường hợp đổi sang Argo Rollouts `kind: Rollout` nhưng thiếu
      `rollout-transform.yaml` trong `kustomization.yaml`).
    - Kiểm tra schema bằng `kubeconform -strict` (hỗ trợ CRD catalog cho Argo Rollouts/CD).
    - Quét bảo mật/cấu hình manifest Kubernetes bằng `checkov` (tự nhận `.checkov.yaml`/`.checkov.yml`
      ở gốc repo GitOps nếu có).
    - **Chỉ `git commit` và `git push` khi tất cả bước kiểm tra đều đạt.**
11. `post/always` archive cả report một phần/lỗi đã có (gồm cả `target/security-reports/gitops/`),
    sau đó dọn workspace.

## Cấu hình SonarCloud cho Jenkins

1. Import repo backend vào SonarQube Cloud và chọn phân tích qua CI. Nếu
   dự án đã bật Automatic Analysis, tắt chế độ đó trước khi dùng Jenkins.
2. Trong môi trường của job Jenkins, đặt `SONAR_ORGANIZATION` và
   `SONAR_PROJECT_KEY` theo đúng organization key và project key trong
   SonarQube Cloud. Đặt `SONAR_REGION` nếu dự án nằm ngoài vùng mặc định EU.
   Checkout cần đầy đủ lịch sử Git để phân tích SCM và new code.
3. Tạo Secret Text `sonarcloud-token` trong Jenkins với token có quyền phân
   tích project. Jenkins cấp token qua `SONAR_TOKEN` trong stage SonarCloud.
4. Chạy job cho `main` và kiểm tra stage **SonarCloud Quality Gate** trong
   Jenkins Console Output. Maven scanner đọc coverage từ
   `target/site/jacoco/jacoco.xml` và hỏi SonarQube Cloud tối đa 300 giây
   để lấy kết quả gate. Cơ chế này dùng kết nối đi từ agent, không cần
   webhook SonarCloud gọi về Jenkins.

Job chỉ chạy stage SonarCloud trên các build có quyền phát hành. Các build
nhánh khác và pull request vẫn chạy Maven build/test.

## Image reference

Tag là `git-<full-commit-SHA>-b<BUILD_NUMBER>-<random-run-suffix>`.
Commit nhận diện source; build number và suffix phân biệt lần build/job.
Không push `latest`. Quy tắc immutable của ECR vẫn phải được duy trì ở registry;
pipeline không thay đổi cấu hình registry và không ghi đè tag đã tồn tại.

Sau push, pipeline lấy `imageDetails[0].imageDigest` từ ECR bằng đúng tag vừa
push. Image GitOps có dạng `<registry>/<repository>@sha256:<digest>`.
Không thay `digest` bằng `newTag`; luồng Sync của EKS yêu cầu digest.
Pipeline kiểm tra tag vẫn trỏ cùng local image ID trước push.

## GitOps, validation và credentials

Jenkins không deploy workload bằng `kubectl apply`. Nó cập nhật
`${GITOPS_OVERLAY_PATH}/kustomization.yaml` (mặc định `overlays/eks`) của
`mosquizto-gitops` bằng `kustomize edit set image`, chạy kiểm tra qua
`operations/check/validate-overlay.sh` của repo GitOps, rồi mới commit/push.
Thay đổi đồng thời trên remote làm push bị từ chối; cần build/review lại, không force-push.

Kết quả kiểm tra overlay được ghi vào `target/security-reports/gitops/` (bên ngoài
thư mục `gitops-temp` để không bao giờ commit report vào repo GitOps):

- `rendered-overlay.yaml`: manifest kết xuất từ `kustomize build`.
- `kubeconform-report.json`: kết quả kiểm tra schema (Kubernetes core + CRD).
- `checkov-report.json`: kết quả quét Checkov (`--framework kubernetes`).
- `validation-summary.json`: tóm tắt trạng thái và mã thoát của từng bước.

Logic validate và test gate thuộc repo GitOps; backend chỉ giữ script smoke test
và Git credential helper. CI riêng GitOps chạy trên PR/push main và gọi cùng
script. Commit digest không còn `[skip ci]`, vì workflow GitOps không push hoặc
build lại ứng dụng nên không tạo vòng lặp. Argo CD cũng theo dõi GitOps main.

GitHub PAT lấy từ Secret Text `github-token` bằng Credentials Binding và
`ci/git-askpass.sh`. Token không nằm trong clone URL hoặc Git remote config.
NVD key lấy từ Secret Text `nvd-api-key`. AWS identity/quyền ECR của agent phải
được chuẩn bị riêng, không được giả định từ comment về LabRole.

Argo CD sync theo Application configuration thực tế. Khi nhóm triển khai
**Argo Rollouts (blue/green)**, Argo CD đồng bộ bản mới lên Service `preview`,
người vận hành/pipeline chạy smoke test API rồi mới promote sang Service `active`.
Rollback thực hiện bằng Git revert về digest/cấu hình tương thích hoặc thao tác
Argo Rollouts/Argo CD theo quy trình đã thống nhất; phải xét tương thích migration
database và dữ liệu search.

## Kiểm tra khởi động image và API smoke test (trước promote)

Dự án **chưa cài `spring-boot-starter-actuator`** trong `pom.xml`, nên không có
endpoint `/actuator/health` (sẽ trả `404`). Startup/readiness probe hiện dùng
`GET /v3/api-docs`.

Script [ci/smoke-test.sh](../ci/smoke-test.sh) hỗ trợ kiểm tra read-only (không ghi
hay sửa dữ liệu DB) cho cả container Docker local lẫn Service `preview` / `active`
của Argo Rollouts:

| Bước | Endpoint | Yêu cầu auth | Kỳ vọng | Ý nghĩa kiểm chứng |
| --- | --- | --- | --- | --- |
| 1 | `GET /v3/api-docs` | Không | `200`, JSON có `openapi` & `paths` | Backend đã boot xong, Spring MVC & OpenAPI hoạt động |
| 3 | `GET /collection/public` | Không | `401` (`code: UNAUTHORIZED`) | `SecurityFilterChain` và `JwtAuthenticationEntryPoint` đang chặn truy cập ẩn danh |
| 4 | `POST /auth/login` | Env `SMOKE_USERNAME` + `SMOKE_PASSWORD` | `200`, có `data.access_token` | Kết nối PostgreSQL, BCrypt, Redis (`@RateLimit`), phát hành JWT |
| 5 | `GET /collection/public?page=1&size=5` | Bearer token | `200`, `status: 200` | Xác thực JWT + truy vấn PostgreSQL/JPA |
| 6 | `GET /collection/search?q=a&page=1&size=5` *(tùy chọn `--with-search`)* | Bearer token | `200` | Kết nối Meilisearch |
| 7 | `GET /recommendation/collections?page=0&size=5` *(tùy chọn `--with-recommendation`)* | Bearer token | `200` | Kết nối Qdrant và mô hình ONNX |

Backend chỉ cung cấp OpenAPI JSON; Swagger UI đã được bỏ khỏi image. Smoke test
không yêu cầu `/swagger-ui/index.html`.

Ví dụ chạy kiểm tra trên container local hoặc Service preview (qua `port-forward`):

```bash
# Kiểm tra cơ bản không cần tài khoản (chờ tối đa 60 giây khi mới khởi động):
bash ci/smoke-test.sh http://localhost:8080 --wait-seconds 60

# Kiểm tra đầy đủ gồm đăng nhập, PostgreSQL, Meilisearch và Qdrant/ONNX:
read -r -p 'Smoke username: ' SMOKE_USERNAME
read -r -s -p 'Smoke password: ' SMOKE_PASSWORD; printf '\n'
export SMOKE_USERNAME SMOKE_PASSWORD
bash ci/smoke-test.sh http://localhost:18080 --wait-seconds 60 --with-search --with-recommendation
unset SMOKE_USERNAME SMOKE_PASSWORD
```

**Lưu ý giới hạn tốc độ:** `POST /auth/login` có `@RateLimit(action = "login", maxRequests = 10, timeWindow = 60)`
(tối đa 10 lần/phút); không lặp gọi login liên tục trong vòng lặp probe.

## Kiểm thử offline script CI

Chạy bộ test offline smoke/credential helper trong `ci/` (HTTP server giả lập,
không cần mạng hay credential). Test validate overlay đã chuyển sang
`operations/check/tests` trong repo GitOps:

```bash
python3 -B -m unittest discover -s ci/tests -v
```

## Giới hạn nghiệm thu

- Gate v1 và script smoke test đã có kiểm thử offline; validate overlay được
  kiểm thử bằng tool thật trong CI GitOps. Việc chạy end-to-end trên Jenkins/EC2, image Docker và
  Argo Rollouts preview phải được nghiệm thu riêng sau khi cấu hình đủ công cụ trên
  agent/môi trường chạy.
- Report hiện tại vẫn có Critical chưa được miễn trừ. Build đỏ vì gate là kết
  quả có thể dự kiến; tích hợp gate không tự nâng dependency hoặc xử lý finding.
- Không đưa report/Secret/generated manifests vào GitOps.
