FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq && \
    apt-get install -y -qq --no-install-recommends openssh-server git bubblewrap ca-certificates && \
    rm -rf /var/lib/apt/lists/* && \
    mkdir -p /var/run/sshd /workspace/lorecraft /run/ollama-bridge

# Non-setuid bwrap: runs unprivileged via rootless user namespaces (--unshare-user)
RUN chmod 0755 /usr/bin/bwrap

# Dedicated unprivileged harness user (no sudo, no access to host /home/wael)
RUN groupadd -g 990 wazir-harness && \
    useradd -r -u 990 -g 990 -m -d /home/wazir-harness -s /bin/bash wazir-harness && \
    chown -R wazir-harness:wazir-harness /workspace/lorecraft && \
    git config --system --add safe.directory /workspace/lorecraft && \
    git config --system user.email "harness@wazir.dev" && \
    git config --system user.name "Qwen ACP Harness"

COPY qwen-code /opt/qwen-code
COPY wazir-harness-forced-dispatch /usr/local/bin/wazir-harness-forced-dispatch
COPY wazir-bwrap-inner /usr/local/bin/wazir-bwrap-inner
COPY authorized_keys /home/wazir-harness/.ssh/authorized_keys

RUN chmod 755 /usr/local/bin/wazir-harness-forced-dispatch /usr/local/bin/wazir-bwrap-inner && \
    chown -R wazir-harness:wazir-harness /home/wazir-harness/.ssh && \
    chmod 700 /home/wazir-harness/.ssh && \
    chmod 600 /home/wazir-harness/.ssh/authorized_keys && \
    ssh-keygen -A && \
    chown wazir-harness:wazir-harness /etc/ssh/ssh_host_* && \
    sed -i 's/^UsePAM yes/UsePAM no/' /etc/ssh/sshd_config && \
    printf '%s\n' \
      'Port 2222' \
      'PidFile /tmp/sshd.pid' \
      'UsePAM no' \
      'AllowUsers wazir-harness' \
      'PasswordAuthentication no' \
      'KbdInteractiveAuthentication no' \
      'PermitRootLogin no' \
      'PubkeyAuthentication yes' \
      'AuthorizedKeysFile /home/wazir-harness/.ssh/authorized_keys' \
      'X11Forwarding no' \
      'AllowTcpForwarding no' \
      'PermitTunnel no' \
      > /etc/ssh/sshd_config.d/wazir-harness.conf

USER 990:990
EXPOSE 2222
CMD ["/usr/sbin/sshd", "-D", "-e"]
