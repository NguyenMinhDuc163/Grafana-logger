# Deployment

## Central LXC

Create an observability LXC with 2 vCPU, 2 GB RAM and a persistent volume (at
least 5 GB) for VictoriaLogs. Copy `central/.env.example` to `central/.env`.
Set a strong Grafana password and replace `VICTORIALOGS_BIND_ADDRESS` with the
LXC private-LAN IP (for example `10.10.1.20`). Allow only workload-host IPs to
reach port 9428.

```bash
cd central
docker compose config --quiet
docker compose pull
docker compose up -d
```

Grafana binds to loopback by default. Put a reverse proxy or Cloudflare Tunnel
in front of it if browser access from another machine is required. Do not
publish VictoriaLogs to the internet.

## Agent on a workload host

Copy `agent/.env.example` to `agent/.env`. Set `HOST_NAME` to a stable unique
value and `VICTORIALOGS_URL` to the private LXC address, for example
`http://10.10.1.20:9428`.

```bash
cd agent
docker compose config --quiet
docker compose pull
docker compose up -d
```

The Vector disk buffer is 256 MiB by default. It lets applications continue
while VictoriaLogs restarts, but uses `drop_newest` rather than applying
backpressure when full.

### Central and agent on the same Linux host

Keep VictoriaLogs bound to `127.0.0.1:9428`. The agent Compose file uses host
networking, so use these values in `agent/.env`:

```dotenv
HOST_NAME=stable-host-name
VICTORIALOGS_URL=http://127.0.0.1:9428
VECTOR_MEMORY_LIMIT=192m
```

All Docker containers are collected. Labels are optional and only improve the
`service_name` and `environment` fields.

## K3s workloads and host services

The `k3s/` directory deploys Vector as a DaemonSet. It reads Pod logs from the
node and the `k3s`, `cloudflared`, and `docker` systemd journals. The default
endpoint assumes VictoriaLogs is on the same K3s node:

```bash
bash k3s/deploy.sh
```

For a VictoriaLogs server on another machine:

```bash
VICTORIALOGS_URL=http://PRIVATE_IP:9428 bash k3s/deploy.sh
```

The collector adds `namespace`, `service_name`, `host_name`, `environment`,
`pod_name`, and `container_name` fields. It starts at the end of existing files,
so deployment does not import an unbounded historical backlog.

## Migration from the old stack

1. Deploy and check the central LXC.
2. Deploy the new Vector agent on `dev-server`.
3. Confirm logs in Grafana Explore and the Logs Overview dashboard.
4. Stop the old combined stack only after confirmation.
5. Delete old volumes only when their retained data is no longer needed.
