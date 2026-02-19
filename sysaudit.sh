#!/bin/bash
# =============================================================================
# SYSAUDIT - Linux Infrastructure Audit Script
# Generates a full report of processes, ports, containers, users, and more.
# Usage: sudo bash sysaudit.sh
# =============================================================================

# ----------- Settings -----------
HOSTNAME=$(hostname)
DATE=$(date '+%Y-%m-%d_%H-%M-%S')
REPORT_DIR="/tmp/sysaudit_${DATE}"
REPORT_FILE="${REPORT_DIR}/report_${HOSTNAME}_${DATE}.txt"

mkdir -p "$REPORT_DIR"

# ----------- Helper functions -----------
section() {
    echo ""                                                          >> "$REPORT_FILE"
    echo "============================================================" >> "$REPORT_FILE"
    echo "  $1"                                                      >> "$REPORT_FILE"
    echo "============================================================" >> "$REPORT_FILE"
    echo ""                                                          >> "$REPORT_FILE"
}

subsection() {
    echo ""              >> "$REPORT_FILE"
    echo "--- $1 ---"   >> "$REPORT_FILE"
}

run() {
    eval "$@" >> "$REPORT_FILE" 2>&1 || echo "(error running: $@)" >> "$REPORT_FILE"
}

# ----------- Header -----------
cat <<EOF > "$REPORT_FILE"
=============================================================
  SYSAUDIT - LINUX INFRASTRUCTURE AUDIT REPORT
=============================================================
  Hostname   : $HOSTNAME
  Date/Time  : $(date '+%Y-%m-%d %H:%M:%S')
  Run by     : $(id)
  Kernel     : $(uname -r)
=============================================================
EOF

# =============================================================================
section "1. SYSTEM INFORMATION"

subsection "OS details"
run cat /etc/os-release

subsection "Uptime and load"
run uptime

subsection "RAM memory"
run free -h

subsection "Disks and partitions"
run df -hT

subsection "Block devices"
run lsblk -f

subsection "System environment variables"
run printenv

# =============================================================================
section "2. USERS AND ACCESS"

subsection "Users with active shell (/etc/passwd)"
grep -vE '(nologin|false)$' /etc/passwd >> "$REPORT_FILE" 2>&1

subsection "Users with UID 0 (root)"
awk -F: '($3 == 0) {print}' /etc/passwd >> "$REPORT_FILE" 2>&1

subsection "System groups (/etc/group)"
run cat /etc/group

subsection "Currently logged in users"
run who

subsection "Last logins (last)"
run last -n 50

subsection "Failed login attempts (lastb)"
lastb -n 50 >> "$REPORT_FILE" 2>&1 || echo "(no permission or lastb not available)" >> "$REPORT_FILE"

subsection "Sudo permissions"
run cat /etc/sudoers
find /etc/sudoers.d/ -type f -exec cat {} \; >> "$REPORT_FILE" 2>&1

subsection "Authorized SSH keys (all users)"
for home_dir in /root /home/*; do
    auth_keys="$home_dir/.ssh/authorized_keys"
    if [ -f "$auth_keys" ]; then
        echo "[$auth_keys]:" >> "$REPORT_FILE"
        cat "$auth_keys" >> "$REPORT_FILE" 2>&1
        echo "" >> "$REPORT_FILE"
    fi
done

# =============================================================================
section "3. RUNNING PROCESSES"

subsection "All processes (ps aux)"
run ps aux

subsection "Process tree"
run pstree -p

subsection "Processes by user (top snapshot)"
run ps -eo user,pid,ppid,%cpu,%mem,start,time,cmd --sort=-%cpu | head -60

# =============================================================================
section "4. NETWORK PORTS AND CONNECTIONS"

subsection "Open TCP/UDP ports (ss)"
run ss -tulnp

subsection "Open ports (netstat, if available)"
netstat -tulnp >> "$REPORT_FILE" 2>&1 || echo "(netstat not available)" >> "$REPORT_FILE"

subsection "Established connections"
run ss -tnp state established

subsection "Firewall rules (iptables)"
iptables -L -n -v >> "$REPORT_FILE" 2>&1 || echo "(no permission or iptables not available)" >> "$REPORT_FILE"

subsection "UFW rules (if available)"
ufw status verbose >> "$REPORT_FILE" 2>&1 || echo "(ufw not available)" >> "$REPORT_FILE"

subsection "Network interfaces"
run ip addr show

subsection "Routes"
run ip route show

subsection "Configured hosts (/etc/hosts)"
run cat /etc/hosts

subsection "DNS configuration (/etc/resolv.conf)"
run cat /etc/resolv.conf

# =============================================================================
section "5. SYSTEMD SERVICES"

subsection "All services and their status"
systemctl list-units --type=service --all --no-pager >> "$REPORT_FILE" 2>&1

subsection "Services enabled at boot"
systemctl list-unit-files --type=service --state=enabled --no-pager >> "$REPORT_FILE" 2>&1

subsection "Failed services"
systemctl --failed --no-pager >> "$REPORT_FILE" 2>&1

# =============================================================================
section "6. DOCKER CONTAINERS"

if command -v docker &>/dev/null; then
    subsection "Docker version"
    run docker version

    subsection "Running containers"
    run docker ps --format "table {{.ID}}\t{{.Image}}\t{{.Command}}\t{{.Status}}\t{{.Ports}}\t{{.Names}}"

    subsection "All containers (including stopped)"
    run docker ps -a --format "table {{.ID}}\t{{.Image}}\t{{.Status}}\t{{.Names}}\t{{.CreatedAt}}"

    subsection "Available Docker images"
    run docker images --format "table {{.Repository}}\t{{.Tag}}\t{{.ID}}\t{{.Size}}\t{{.CreatedAt}}"

    subsection "Docker volumes"
    run docker volume ls

    subsection "Docker networks"
    run docker network ls

    subsection "Inspect each running container"
    for container in $(docker ps -q 2>/dev/null); do
        name=$(docker inspect --format '{{.Name}}' "$container" 2>/dev/null | sed 's/\///')
        echo "" >> "$REPORT_FILE"
        echo ">>> Container: $name ($container)" >> "$REPORT_FILE"
        docker inspect "$container" >> "$REPORT_FILE" 2>&1
    done

    subsection "Docker Compose stacks (via labels)"
    docker ps --format "{{.Label \"com.docker.compose.project\"}}" 2>/dev/null | sort -u >> "$REPORT_FILE" 2>&1

    subsection "docker-compose.yml files found on system"
    find / -name "docker-compose.yml" -o -name "docker-compose.yaml" 2>/dev/null | head -30 >> "$REPORT_FILE"
    while IFS= read -r f; do
        echo "" >> "$REPORT_FILE"
        echo ">>> File: $f" >> "$REPORT_FILE"
        cat "$f" >> "$REPORT_FILE" 2>&1
    done < <(find / -name "docker-compose.yml" -o -name "docker-compose.yaml" 2>/dev/null | head -30)

else
    echo "Docker is not installed on this machine." >> "$REPORT_FILE"
fi

# =============================================================================
section "7. PODMAN CONTAINERS"

if command -v podman &>/dev/null; then
    subsection "Running Podman containers"
    run podman ps -a

    subsection "Podman images"
    run podman images
else
    echo "Podman is not installed on this machine." >> "$REPORT_FILE"
fi

# =============================================================================
section "8. KUBERNETES / K3S / MINIKUBE"

for k8s_cmd in kubectl k3s minikube; do
    if command -v "$k8s_cmd" &>/dev/null; then
        subsection "Kubernetes via: $k8s_cmd"
        $k8s_cmd get nodes 2>/dev/null              >> "$REPORT_FILE" || true
        $k8s_cmd get pods --all-namespaces 2>/dev/null >> "$REPORT_FILE" || true
        $k8s_cmd get services --all-namespaces 2>/dev/null >> "$REPORT_FILE" || true
        $k8s_cmd get deployments --all-namespaces 2>/dev/null >> "$REPORT_FILE" || true
    fi
done

# =============================================================================
section "9. WEB SERVERS AND DATABASES"

subsection "Nginx - status and config"
if command -v nginx &>/dev/null; then
    nginx -v >> "$REPORT_FILE" 2>&1
    nginx -T >> "$REPORT_FILE" 2>&1
else
    echo "Nginx not found." >> "$REPORT_FILE"
fi

subsection "Apache - status and config"
if command -v apache2 &>/dev/null || command -v httpd &>/dev/null; then
    apachectl -V >> "$REPORT_FILE" 2>&1 || httpd -V >> "$REPORT_FILE" 2>&1
    apachectl -S >> "$REPORT_FILE" 2>&1 || true
else
    echo "Apache not found." >> "$REPORT_FILE"
fi

subsection "MySQL/MariaDB - status"
if command -v mysql &>/dev/null; then
    mysql -e "SHOW DATABASES;" 2>/dev/null >> "$REPORT_FILE" || echo "(MySQL: access denied without password)" >> "$REPORT_FILE"
    systemctl status mysql mariadb 2>/dev/null >> "$REPORT_FILE" || true
else
    echo "MySQL/MariaDB not found." >> "$REPORT_FILE"
fi

subsection "PostgreSQL - status"
if command -v psql &>/dev/null; then
    psql -U postgres -c "\l" 2>/dev/null >> "$REPORT_FILE" || echo "(PostgreSQL: no direct access)" >> "$REPORT_FILE"
else
    echo "PostgreSQL not found." >> "$REPORT_FILE"
fi

subsection "Redis - status"
if command -v redis-cli &>/dev/null; then
    redis-cli info 2>/dev/null >> "$REPORT_FILE" || echo "(Redis: no access)" >> "$REPORT_FILE"
else
    echo "Redis not found." >> "$REPORT_FILE"
fi

# =============================================================================
section "10. SCHEDULED TASKS (CRON)"

subsection "Root crontab"
crontab -l >> "$REPORT_FILE" 2>&1 || echo "(no crontab for root)" >> "$REPORT_FILE"

subsection "Crontabs for all users"
for user in $(cut -f1 -d: /etc/passwd); do
    crontab_output=$(crontab -u "$user" -l 2>/dev/null)
    if [ -n "$crontab_output" ]; then
        echo "[$user]:" >> "$REPORT_FILE"
        echo "$crontab_output" >> "$REPORT_FILE"
        echo "" >> "$REPORT_FILE"
    fi
done

subsection "Files in /etc/cron*"
ls -la /etc/cron* /var/spool/cron/crontabs/ 2>/dev/null >> "$REPORT_FILE"
find /etc/cron* -type f -exec echo ">>> {}" \; -exec cat {} \; >> "$REPORT_FILE" 2>&1

subsection "Systemd timers"
systemctl list-timers --all --no-pager >> "$REPORT_FILE" 2>&1

# =============================================================================
section "11. INSTALLED PACKAGES"

subsection "Package manager and installed packages"
if command -v dpkg &>/dev/null; then
    dpkg -l >> "$REPORT_FILE" 2>&1
elif command -v rpm &>/dev/null; then
    rpm -qa >> "$REPORT_FILE" 2>&1
fi

subsection "Installed programming languages"
for lang in python3 python node nodejs java ruby go php perl; do
    if command -v "$lang" &>/dev/null; then
        echo -n "$lang: " >> "$REPORT_FILE"
        $lang --version 2>&1 | head -1 >> "$REPORT_FILE"
    fi
done

subsection "pip packages (Python)"
pip3 list 2>/dev/null >> "$REPORT_FILE" || pip list 2>/dev/null >> "$REPORT_FILE" || echo "pip not available" >> "$REPORT_FILE"

subsection "Global npm packages"
npm list -g --depth=0 2>/dev/null >> "$REPORT_FILE" || echo "npm not available" >> "$REPORT_FILE"

# =============================================================================
section "12. FILES AND DIRECTORIES"

subsection "SUID binaries (privilege escalation risk)"
find / -perm -4000 -type f 2>/dev/null >> "$REPORT_FILE"

subsection "Files modified in the last 24h (excluding /proc /sys /dev)"
find / -newer /tmp -maxdepth 8 \( -path /proc -o -path /sys -o -path /dev \) -prune -o -type f -print 2>/dev/null | head -100 >> "$REPORT_FILE"

subsection "Common application directories"
for dir in /opt /srv /app /var/www /home /root /etc/nginx /etc/apache2 /etc/ssl; do
    if [ -d "$dir" ]; then
        echo ">>> $dir" >> "$REPORT_FILE"
        ls -la "$dir" >> "$REPORT_FILE" 2>&1
        echo "" >> "$REPORT_FILE"
    fi
done

subsection ".env files found on system (locations only)"
find / -maxdepth 8 -name ".env" -not -path "*/proc/*" -not -path "*/sys/*" 2>/dev/null | head -20 >> "$REPORT_FILE"
echo "Note: file contents not displayed for security. Review .env files listed above manually." >> "$REPORT_FILE"

# =============================================================================
section "13. RELEVANT LOGS"

subsection "Last 100 lines of syslog"
tail -100 /var/log/syslog 2>/dev/null >> "$REPORT_FILE" || tail -100 /var/log/messages 2>/dev/null >> "$REPORT_FILE" || echo "Log not found." >> "$REPORT_FILE"

subsection "Last 100 lines of auth.log"
tail -100 /var/log/auth.log 2>/dev/null >> "$REPORT_FILE" || echo "auth.log not found." >> "$REPORT_FILE"

subsection "Docker container logs (last 50 lines each)"
if command -v docker &>/dev/null; then
    for container in $(docker ps -q 2>/dev/null); do
        name=$(docker inspect --format '{{.Name}}' "$container" 2>/dev/null | sed 's/\///')
        echo "" >> "$REPORT_FILE"
        echo ">>> Logs for container: $name" >> "$REPORT_FILE"
        docker logs --tail=50 "$container" >> "$REPORT_FILE" 2>&1
    done
fi

# =============================================================================
section "14. SUMMARY"

echo "Hostname             : $HOSTNAME"                                                                   >> "$REPORT_FILE"
echo "Collection date      : $(date '+%Y-%m-%d %H:%M:%S')"                                               >> "$REPORT_FILE"
echo "Operating system     : $(grep PRETTY /etc/os-release | cut -d= -f2 | tr -d '"')"                   >> "$REPORT_FILE"
echo "Kernel               : $(uname -r)"                                                                 >> "$REPORT_FILE"
echo "Uptime               : $(uptime -p 2>/dev/null || uptime)"                                          >> "$REPORT_FILE"
echo ""                                                                                                   >> "$REPORT_FILE"
echo "Running containers (Docker) : $(docker ps -q 2>/dev/null | wc -l || echo 'N/A')"                   >> "$REPORT_FILE"
echo "Active services (systemd)   : $(systemctl list-units --type=service --state=running --no-pager | grep running | wc -l)" >> "$REPORT_FILE"
echo "Open ports (TCP/UDP)        : $(ss -tulnp | tail -n +2 | wc -l)"                                   >> "$REPORT_FILE"
echo "Users with shell            : $(grep -vE '(nologin|false)$' /etc/passwd | wc -l)"                  >> "$REPORT_FILE"
echo ""                                                                                                   >> "$REPORT_FILE"
echo "Report saved to: $REPORT_FILE"                                                                      >> "$REPORT_FILE"

# ----------- Archive report -----------
ARCHIVE="${REPORT_DIR}.tar.gz"
tar -czf "$ARCHIVE" -C "$(dirname "$REPORT_DIR")" "$(basename "$REPORT_DIR")" 2>/dev/null

echo ""
echo "============================================================"
echo "  AUDIT COMPLETE"
echo "============================================================"
echo "  Report : $REPORT_FILE"
echo "  Archive: $ARCHIVE"
echo "============================================================"
echo ""
echo "To copy to your local machine:"
echo "  scp user@${HOSTNAME}:${ARCHIVE} ."
echo ""
