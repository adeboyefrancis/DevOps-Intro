# Lab 7 — Idempotent Deployment with Vagrant & Ansible

Automated deployment and configuration management of the **QuickNotes** service using a Docker-backed Vagrant VM and a containerized Ansible control node.

---

## Architecture & Network Topology

Both containers run on Docker's default `bridge` network so Ansible can connect directly to the target VM over internal port `22`.

| Role             | Container Name   | Image                             | Internal IPv4 (`bridge`) | Exposed Host Ports                            |
| :--------------- | :--------------- | :-------------------------------- | :----------------------- | :-------------------------------------------- |
| **Target VM**    | `quicknotes_dev` | `rofrano/vagrant-provider:ubuntu` | `192.168.215.2`          | `127.0.0.1:2250->22`, `127.0.0.1:18080->8080` |
| **Control Node** | `ansible`        | `ubuntu:22.04`                    | `192.168.215.3`          | None (outbound SSH only)                      |

---

## Prerequisites

- [Docker](https://docker.com) (or OrbStack / Docker Desktop)
- [Vagrant](https://hashicorp.com)

---

## Task 1 — Idempotent Deploy

### 1. Provision the Target VM & Ansible Control Container

Start the Vagrant environment using the Docker provider:

```bash
vagrant up --provider=docker
```

Launch an Ubuntu container for Ansible with the current project directory bind-mounted:

```bash
docker run -dit --name ansible -v "$(pwd)/ansible:/root/workspace" -w /workspace ubuntu:22.04 /bin/bash
```

Install Ansible inside the `ansible` container:

```bash
docker exec -it ansible bash -c "apt-get update && apt-get install -y ansible openssh-client"
```

### 2. Configure SSH Access & Inventory

Retrieve the Vagrant container's `bridge` IPv4 address and inspect `vagrant ssh-config` for connection details:

```bash
# Inspect Vagrant SSH configuration
vagrant ssh-config

# Fetch Vagrant container bridge IPv4
docker inspect -f '{{.NetworkSettings.Networks.bridge.IPAddress}}' quicknotes_dev
```

Copy Vagrant's generated private key into the `ansible` container and set strict permissions:

```bash
docker exec ansible mkdir -p /root/.ssh
docker cp .vagrant/machines/quicknotesvm/docker/private_key ansible:/root/.ssh/vagrant_key
docker exec ansible chmod 600 /root/.ssh/vagrant_key
```

Create `ansible/inventory.ini` pointing to the container's bridge IP and internal SSH port:

```ini
[quicknotes_vm]
quicknotes ansible_host=192.168.215.2 ansible_port=22 ansible_user=vagrant ansible_ssh_private_key_file=/root/.ssh/vagrant_key ansible_ssh_common_args='-o StrictHostKeyChecking=no -o PubkeyAcceptedKeyTypes=+ssh-rsa -o HostKeyAlgorithms=+ssh-rsa'
```

Verify connectivity from the control node:

```bash
docker exec -it ansible ansible -i ansible/inventory.ini quicknotes_vm -m ping
```

### 3. Run the Playbook & Verify Deployment

- Write Playbook structure

```yaml
- name: Install and run QuickNotes
  hosts: quicknotes_vm
  become: true
  vars:
    quicknotes_version: "0.1.0"
    listen_addr: ":8080"

  tasks:
    - name: Create system user
      user:
        name: quicknotes
        system: true
        shell: /usr/sbin/nologin
      check_mode: false

    - name: Copy binary
      copy:
        src: "files/quicknotes-{{ quicknotes_version }}"
        dest: /usr/local/bin/quicknotes
        owner: quicknotes
        mode: "0755"
      notify: restart quicknotes

    - name: Install systemd unit
      template:
        src: templates/quicknotes.service.j2
        dest: /etc/systemd/system/quicknotes.service
      notify: restart quicknotes

    - name: Enable + start service
      systemd:
        name: quicknotes
        enabled: true
        state: started
        daemon_reload: true

  handlers:
    - name: restart quicknotes
      systemd:
        name: quicknotes
        state: restarted
```

- Execute a dry-run (`--check`) followed by the actual deployment inside the `ansible` container:

```bash
# Dry-run
docker exec -it ansible ansible-playbook -i ansible/inventory.ini ansible/playbook.yaml --check

# Actual deployment
docker exec -it ansible ansible-playbook -i ansible/inventory.ini ansible/playbook.yaml
```

Verify from the host machine via Vagrant's forwarded port (`18080`):

```bash
curl -s http://localhost:18080/health   # Should return healthy status
curl -s http://localhost:18080/notes    # Should return seeded notes (not [])
```

---

## Task 2 — Prove Idempotency & Selective Re-run

### 1. Zero-Change Re-run (Idempotency Check)

Re-run the playbook without making any changes to verify that Ansible reports `changed=0`:

```bash
docker exec -it ansible ansible-playbook -i ansible/inventory.ini ansible/playbook.yaml
```

Expected `PLAY RECAP`:

```text
quicknotes                 : ok=X    changed=0    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```

### 2. Variable Tweak (Selective Change & Handler Trigger)

Update a template-controlled variable (e.g., change `listen_addr` from `:8080` to `:9090` in your playbook/group vars) and re-run:

```bash
docker exec -it ansible ansible-playbook -i ansible/inventory.ini ansible/playbook.yaml
```

Expected behavior in output:

- **Template task:** `changed: [quicknotes]` (`changed=1`)
- **Handler (`restart quicknotes`):** Invoked automatically via `notify`
- **All other tasks:** `ok` (no unnecessary changes)

### 3. Preview Changes with `--check --diff`

Make a third variable adjustment (e.g., revert `listen_addr` back to `:8080` or update another config parameter) and preview the exact file diff without applying changes:

```bash
docker exec -it ansible ansible-playbook -i ansible/inventory.ini ansible/playbook.yaml --check --diff
```

Example diff output captured:

```diff

PLAY [Install and run QuickNotes] ************************************************************************************

TASK [Gathering Facts] ***********************************************************************************************
ok: [quicknotes]

TASK [Create system user] ********************************************************************************************
ok: [quicknotes]

TASK [Copy binary] ***************************************************************************************************
ok: [quicknotes]

TASK [Install systemd unit] ******************************************************************************************
--- before: /etc/systemd/system/quicknotes.service
+++ after: /root/.ansible/tmp/ansible-local-5789c4tm0xx6/tmp686kavpl/quicknotes.service.j2
@@ -6,7 +6,7 @@
 ExecStart=/usr/local/bin/quicknotes
 Restart=on-failure
 User=quicknotes
-Environment=ADDR=:9090
+Environment=ADDR=:8080
 Environment=DATA_PATH=/var/lib/quicknotes/notes.json

 [Install]

changed: [quicknotes]

TASK [Enable + start service] ****************************************************************************************
changed: [quicknotes]

RUNNING HANDLER [restart quicknotes] *********************************************************************************
changed: [quicknotes]

PLAY RECAP ***********************************************************************************************************
quicknotes                 : ok=6    changed=3    unreachable=0    failed=0    skipped=0    rescued=0    ignored=0
```
