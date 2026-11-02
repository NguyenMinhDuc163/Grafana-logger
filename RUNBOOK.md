# Runbook triển khai Grafana Logger

Runbook này dùng để triển khai một hệ thống log tập trung với:

- **VictoriaLogs** lưu và tìm kiếm log.
- **Grafana** hiển thị dashboard và Explore.
- **Vector Docker agent** thu log container Docker.
- **Vector K3s agent** thu log Pod Kubernetes và journal của host.

Các thành phần độc lập với ứng dụng được giám sát. Có thể triển khai Docker,
K3s hoặc cả hai cùng lúc.

## 1. Chọn mô hình triển khai

| Nhu cầu | Thành phần cần chạy |
| --- | --- |
| Chỉ lưu log Docker | `central/` và `agent/` |
| Chỉ lưu log K3s | `central/` và `k3s/` |
| Máy có cả Docker và K3s | `central/`, `agent/` và `k3s/` |
| Central ở máy riêng | `central/` trên máy log; agent trên từng máy workload |

Luồng dữ liệu:

```text
Docker containers -> Vector Docker --+
                                     +-> VictoriaLogs -> Grafana
K3s Pods + systemd -> Vector K3s -----+
```

VictoriaLogs dùng cổng `9428`. Grafana dùng cổng host được đặt trong
`central/.env`; cấu hình hiện tại dùng `3339`.

## 2. Điều kiện trước khi triển khai

Máy central cần:

- Linux và Docker Compose.
- Tối thiểu 2 GB RAM, 5 GB dung lượng trống cho môi trường nhỏ.
- Một thư mục persistent của Docker; Compose tự tạo volume cho Grafana và
  VictoriaLogs.

Máy agent Docker cần Docker và quyền đọc `/var/run/docker.sock`.

Máy agent K3s cần `kubectl` trỏ đúng cluster và quyền tạo Namespace,
DaemonSet, ServiceAccount, ClusterRole và ClusterRoleBinding.

Kiểm tra trước khi thao tác:

```bash
docker compose version
docker info >/dev/null
kubectl config current-context  # chỉ cần khi triển khai K3s
kubectl get nodes               # chỉ cần khi triển khai K3s
```

## 3. Triển khai central bằng Docker Compose

Vào repository và tạo file môi trường:

```bash
cd Grafana-logger/central
cp .env.example .env
chmod 600 .env
```

### Central và agent trên cùng một máy

Dùng cấu hình tương tự:

```dotenv
LOG_RETENTION=2d
LOG_MAX_DISK=1GiB

VICTORIALOGS_BIND_ADDRESS=127.0.0.1
VICTORIALOGS_PORT=9428
VICTORIALOGS_MEMORY_LIMIT=1g

GRAFANA_BIND_ADDRESS=127.0.0.1
GRAFANA_PORT=3339
GRAFANA_ADMIN_USER=admin
GRAFANA_ADMIN_PASSWORD=THAY_BANG_MAT_KHAU_MANH

GRAFANA_LOGGING_IMAGE=nguyenduc1603/central-logging:grafana-latest
GRAFANA_MEMORY_LIMIT=384m
```

### Central ở máy riêng

Đặt `VICTORIALOGS_BIND_ADDRESS` bằng IP private LAN của máy central, ví dụ
`10.10.1.20`. Chỉ cho phép IP các agent truy cập TCP `9428`. Grafana có thể
tiếp tục bind loopback nếu `cloudflared` hoặc reverse proxy chạy trên cùng máy.

Không đưa `.env` vào Git và không publish VictoriaLogs trực tiếp ra Internet.

Khởi động central:

```bash
docker compose config --quiet
docker compose pull
docker compose up -d
docker compose ps
```

Kiểm tra:

```bash
curl -fsS http://127.0.0.1:9428/health
curl -fsS http://127.0.0.1:3339/api/health
```

Nếu central dùng IP/port khác, thay địa chỉ trong hai lệnh kiểm tra.

## 4. Triển khai Vector cho Docker

Trên mỗi máy chạy Docker workload:

```bash
cd Grafana-logger/agent
cp .env.example .env
chmod 600 .env
```

Nếu VictoriaLogs ở cùng máy:

```dotenv
HOST_NAME=ten-may-on-dinh
VICTORIALOGS_URL=http://127.0.0.1:9428
VECTOR_MEMORY_LIMIT=192m
```

Nếu VictoriaLogs ở máy central riêng:

```dotenv
HOST_NAME=ten-may-on-dinh
VICTORIALOGS_URL=http://10.10.1.20:9428
VECTOR_MEMORY_LIMIT=192m
```

`HOST_NAME` phải khác nhau giữa các máy. Không dùng hostname thay đổi theo mỗi
lần deploy.

Khởi động agent:

```bash
docker compose config --quiet
docker compose pull
docker compose up -d
docker compose ps
docker compose logs --tail=50 vector
```

Agent tự thu toàn bộ container Docker. Có thể thêm label để tên trong Grafana
dễ đọc hơn:

```yaml
services:
  my-service:
    labels:
      logging.service: "my-service"
      logging.environment: "production"
    logging:
      driver: local
      options:
        max-size: "20m"
        max-file: "3"
```

Nếu không có label, `service_name` lấy theo tên container và `environment` là
`unknown`.

## 5. Triển khai Vector cho K3s

Vector K3s chạy dưới dạng DaemonSet, một Pod trên mỗi node. Nó thu:

- Log stdout/stderr của toàn bộ Pod.
- Metadata namespace, Pod, container, node và label ứng dụng.
- Journal của `k3s.service`, `cloudflared.service`, `docker.service`.

Nếu VictoriaLogs chạy trên chính node K3s:

```bash
cd Grafana-logger
bash k3s/deploy.sh
```

DaemonSet dùng host network nên endpoint mặc định
`http://127.0.0.1:9428` truy cập được VictoriaLogs trên node.

Nếu VictoriaLogs ở máy central riêng:

```bash
cd Grafana-logger
VICTORIALOGS_URL=http://10.10.1.20:9428 bash k3s/deploy.sh
```

Kiểm tra:

```bash
kubectl -n observability get daemonset,pods -o wide
kubectl -n observability logs daemonset/vector-k3s --tail=50
kubectl auth can-i list pods \
  --as=system:serviceaccount:observability:vector-k3s --all-namespaces
```

Pod cần `1/1 Running`; lệnh quyền cuối cần trả `yes`.

Collector bắt đầu ở cuối file log hiện có. Nó thu log mới từ lúc triển khai,
không nhập toàn bộ lịch sử cũ trên node.

## 6. Chạy Docker và K3s cùng lúc

Đây là mô hình đang dùng trên máy hiện tại:

1. Chạy `central/` để có Grafana và VictoriaLogs.
2. Chạy `agent/` để thu log Docker.
3. Chạy `bash k3s/deploy.sh` để thu log K3s và systemd.

Hai agent thêm trường khác nhau để tránh lẫn nguồn:

| Nguồn | `namespace` | `environment` |
| --- | --- | --- |
| Docker | `docker` | label hoặc `unknown` |
| Pod K3s | namespace thật của Pod | `k3s` |
| systemd host | `host` | `host` |

## 7. Mở Grafana và Cloudflare Tunnel

Mở trực tiếp trên máy central:

```text
http://127.0.0.1:3339
```

Nếu `cloudflared` chạy trên cùng máy, cấu hình Published application:

```text
Service type: HTTP
Service URL: http://127.0.0.1:3339
```

Ví dụ hostname: `logs.example.com`. Nên bảo vệ hostname bằng Cloudflare Access.
Không tạo route công khai tới port `9428`.

## 8. Đổi mật khẩu Grafana

`GRAFANA_ADMIN_PASSWORD` chỉ tạo mật khẩu khi database Grafana mới hoàn toàn.
Sửa `.env` sau đó chưa làm mật khẩu trong database thay đổi.

Sau khi lưu mật khẩu mới trong `central/.env`, chạy tại `central/`:

```bash
docker compose up -d --force-recreate grafana
read -rsp 'New Grafana admin password: ' GRAFANA_NEW_PASSWORD
printf '\n'
docker compose exec -T grafana \
  grafana cli admin reset-admin-password "$GRAFANA_NEW_PASSWORD"
unset GRAFANA_NEW_PASSWORD
```

Đăng nhập bằng username trong `GRAFANA_ADMIN_USER`, mặc định là `admin`.

## 9. Kiểm tra log đã vào VictoriaLogs

Kiểm tra số log theo namespace và service mà không in nội dung log:

```bash
curl -sS http://127.0.0.1:9428/select/logsql/query \
  -d 'query=_time:10m | stats by (source_type,namespace,service_name) count()' \
  -d 'limit=100'
```

Trong Grafana mở **Dashboards → Logs**. Các dashboard mặc định:

- `Logs Overview`: toàn bộ hệ thống.
- `Dragon Ball Logs`: namespace `dragon-ball`.
- `System Logs`: Headlamp, Telegram, K3s, host và Docker.

Trong **Explore**, có thể tìm bằng LogsQL:

```text
namespace:dragon-ball
namespace:headlamp level:ERROR
namespace:docker service_name:my-service
namespace:host service_name:cloudflared
```

## 10. Thêm dự án hoặc nhóm log mới

Thông thường không cần sửa Vector:

- Docker agent tự thu container mới.
- K3s agent tự thu Pod mới trên các node.
- Ứng dụng chỉ cần ghi log ra stdout/stderr.

Để có dashboard riêng trong folder **Logs**, sao chép dashboard gần giống nhất:

```bash
cd Grafana-logger
cp central/grafana/provisioning/dashboards/dragon-ball-logs.json \
  central/grafana/provisioning/dashboards/my-project-logs.json
```

Sửa bốn phần trong file mới:

1. `uid`: phải duy nhất, ví dụ `my-project-logs`.
2. `title`: tên hiển thị, ví dụ `My Project Logs`.
3. `tags`: tag của dự án.
4. Tất cả selector `namespace:dragon-ball` thành selector mới, ví dụ
   `namespace:my-project`.

Nếu dự án trải trên nhiều namespace, dùng:

```text
namespace:in("project-api","project-worker","project-jobs")
```

Kiểm tra JSON trước khi nạp:

```bash
node -e 'JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")); console.log("valid")' \
  central/grafana/provisioning/dashboards/my-project-logs.json
```

Grafana tự đọc file trong tối đa 30 giây. Có thể nạp ngay bằng:

```bash
cd central
docker compose restart grafana
```

Nếu muốn tạo **folder Grafana khác ngoài Logs**, thêm provider mới trong
`central/grafana/provisioning/dashboards/dashboards.yaml`, đặt `folder` và
`folderUid` mới, rồi trỏ `options.path` tới thư mục JSON riêng.

## 11. Cập nhật, restart và reboot

Cập nhật central hoặc Docker agent:

```bash
docker compose pull
docker compose up -d
docker compose ps
```

Cập nhật K3s agent sau khi sửa `k3s/vector.yaml` hoặc manifest:

```bash
bash k3s/deploy.sh
```

Các container Compose có `restart: unless-stopped`; K3s DaemonSet cũng tự tạo
lại Pod. Nếu Docker và K3s được enable bằng systemd, toàn bộ stack tự chạy lại
sau reboot.

## 12. Dữ liệu, retention và sao lưu

`central/.env` điều khiển thời gian và dung lượng lưu:

```dotenv
LOG_RETENTION=2d
LOG_MAX_DISK=1GiB
```

VictoriaLogs và Grafana dùng Docker volumes:

```bash
docker volume ls | grep observability
```

Không chạy `docker compose down -v` nếu cần giữ log, user, dashboard chỉnh từ
UI hoặc cấu hình Grafana. `docker compose down` không có `-v` giữ lại volume.

Các dashboard JSON được provisioning từ Git nên cần commit/push sau khi sửa.
Dashboard chỉ tạo trong UI cần sao lưu riêng nếu muốn tái triển khai.

## 13. Xử lý lỗi nhanh

### Grafana không mở

```bash
cd central
docker compose ps
docker compose logs --tail=100 grafana
curl -v http://127.0.0.1:3339/api/health
```

### Không thấy log Docker

```bash
cd agent
docker compose ps
docker compose logs --tail=100 vector
docker logs --tail=20 TEN_CONTAINER
```

Xác nhận `VICTORIALOGS_URL` truy cập được từ máy agent.

### Không thấy log K3s

```bash
kubectl -n observability get pods
kubectl -n observability logs daemonset/vector-k3s --tail=100
kubectl get pods -A
```

Xác nhận `/var/log/pods` tồn tại trên node và ServiceAccount có quyền
`get/list/watch` Pods, Namespaces, Nodes.

### Có log nhưng dashboard trống

- Mở `Logs Overview` hoặc Explore để kiểm tra dữ liệu gốc.
- Mở rộng time range.
- Kiểm tra selector `namespace`, `service_name`, `environment`, `level`.
- Log cũ trước lúc Vector được triển khai có thể không được nhập.

### VictoriaLogs đầy đĩa

Giảm `LOG_RETENTION` hoặc `LOG_MAX_DISK`, tạo lại container central và kiểm tra
volume. Không xóa volume khi chưa xác nhận log cũ không còn cần thiết.
