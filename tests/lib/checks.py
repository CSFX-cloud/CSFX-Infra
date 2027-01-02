import time

PKI_ISOLATION = "csfx-pki-isolation"
SSH_TRUST_ISOLATION = "csfx-ssh-trust-isolation"
SSH_USER_CA = "/var/lib/csfx-ssh/user-ca.pub"
HEALTH = "curl -sk -o /dev/null -w '%{http_code}' https://localhost:8000/api/ready"
ETCD_CLIENT = "/etc/csfx/etcd-client"
FOREIGN_ETCD_KEYS = [
    ("volume-manager", "/csfx/leaders/scheduler"),
    ("object-storage", "/csfx/leaders/failover-controller"),
    ("gateway", "/csfx/leaders/scheduler"),
    ("sdn-controller", "/csfx/ipam/mgmt/10.100.255.250"),
    ("sdn-controller", "/csfx/ipam/mgmt-sites/block/250"),
    ("registry", "/csfx/ipam/00000000-0000-0000-0000-000000000000/10.0.0.2"),
]
OWN_ETCD_KEYS = [
    ("sdn-controller", "/csfx/ipam/00000000-0000-0000-0000-000000000000/10.0.0.2"),
    ("sdn-controller", "/csfx/ipam/ffffffff-ffff-ffff-ffff-ffffffffffff/10.0.0.2"),
    ("registry", "/csfx/ipam/mgmt/10.100.255.250"),
]
SETTLE_SECONDS = 60
FAILED_GRACE_SECONDS = 120
FAILED_POLL_SECONDS = 5
AGENT_CONFIG = "/var/lib/csfx-agent/config.json"
OPENBAO_MATERIAL = "/etc/csfx/ca.crt /etc/csfx/openbao-init.json /etc/csfx/openbao-*-client.crt"
CONSOLE_HELPER = "$(grep -o '/nix/store/[^ ]*-csfx-console-helper' /etc/sudoers | head -n 1)"
SSH_KEYS = {
    "ssh-approver": "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAILBKGRMi+5TMLo0U4OakGxN0Or9q0vUJr03d9Kcw6jL6AAAABHNzaDo=",
    "ssh-sudo-key": "sk-ssh-ed25519@openssh.com AAAAGnNrLXNzaC1lZDI1NTE5QG9wZW5zc2guY29tAAAAIKpkVqJrjNLj7F6JSZeBsoTOWx4Omsk8TWVtDjmC1pBJAAAADXNzaDpjc2Z4LXN1ZG8=",
}
GATEWAY_PID = "systemctl show -p MainPID --value csfx-api-gateway.service"
OPENBAO_TLS = "/var/lib/csfx-data/openbao/tls"
OPENBAO_LOGIN = (
    f"--cacert /etc/csfx/ca.crt --cert {OPENBAO_TLS}/server.crt --key {OPENBAO_TLS}/server.key "
    "https://127.0.0.1:8200/v1/auth/approle/login"
)
DIAGNOSTIC_JOURNAL = "journalctl -b --no-pager -o short-monotonic -n 400 -u 'csfx-*' -u etcd -u patroni"


def wait_healthy():
    machine.wait_until_succeeds(f"{HEALTH} | grep -x 204", timeout=900)


def snapshot():
    output = machine.succeed("systemctl show '*.service' -p Id,ActiveState,NRestarts,Type")
    units = {}
    for block in output.strip().split("\n\n"):
        props = dict(line.split("=", 1) for line in block.splitlines())
        units[props["Id"]] = (props["ActiveState"], int(props["NRestarts"]), props["Type"])
    return units


def restarting_units():
    first = snapshot()
    time.sleep(SETTLE_SECONDS)
    second = snapshot()
    return {
        unit: restarts
        for unit, (_, restarts, _) in second.items()
        if unit in first and restarts > first[unit][1]
    }


def failed_units():
    return machine.succeed("systemctl --failed --no-legend --plain | cut -d' ' -f1").split()


def assert_no_failed_units():
    deadline = time.monotonic() + FAILED_GRACE_SECONDS
    failed = failed_units()
    while failed and time.monotonic() < deadline:
        time.sleep(FAILED_POLL_SECONDS)
        failed = failed_units()
    assert not failed, f"units failed: {failed}"


def assert_openbao_material():
    machine.succeed(
        f"for file in {OPENBAO_MATERIAL}; do "
        "test -s \"$file\" || { echo \"[ERROR] openbao material missing or empty file=$file\" >&2; exit 1; }; "
        "done"
    )


def assert_console_registers_ssh_keys():
    as_console = f"runuser -u csfx-console -- /run/wrappers/bin/sudo -n {CONSOLE_HELPER}"
    for command, key in SSH_KEYS.items():
        machine.succeed(f"echo '{key}' > /tmp/hardware-key.pub")
        machine.succeed(f"{as_console} {command} add vmtest /tmp/hardware-key.pub")
        machine.succeed(f"{as_console} {command} list | grep -F '{key}'")
        machine.succeed(f"{as_console} {command} remove vmtest")


def etcd_put_as(user, key):
    return f"csfx-etcdctl --cert={ETCD_CLIENT}/{user}.crt --key={ETCD_CLIENT}/{user}.key put {key} probe 2>&1"


def assert_etcd_boundaries():
    machine.wait_until_succeeds("csfx-etcdctl auth status | grep -F 'Authentication Status: true'", timeout=300)
    for user, key in FOREIGN_ETCD_KEYS:
        machine.wait_until_succeeds(f"({etcd_put_as(user, key)} || true) | grep -F 'permission denied'", timeout=300)
    for user, key in OWN_ETCD_KEYS:
        machine.succeed(etcd_put_as(user, key))
        machine.succeed(f"csfx-etcdctl del {key}")


def assert_kernel_locked_down():
    machine.succeed("grep -F '[integrity]' /sys/kernel/security/lockdown")


def assert_node_healthy():
    machine.wait_for_unit("csfx-cp-ready.service", timeout=1200)
    wait_healthy()
    machine.wait_for_file(AGENT_CONFIG, timeout=600)
    looping = restarting_units()
    assert not looping, f"units restart in a loop: {looping}"
    assert_no_failed_units()
    if not STOCK_KERNEL:
        assert_kernel_locked_down()
    assert_openbao_material()
    machine.succeed(PKI_ISOLATION)
    assert_etcd_boundaries()
    machine.succeed(f"{CONSOLE_HELPER} diagnose-summary")
    assert_console_registers_ssh_keys()


def assert_agent_cannot_open_ssh():
    machine.wait_for_file(SSH_USER_CA, timeout=300)
    machine.succeed(SSH_TRUST_ISOLATION)


def env_value(name):
    return machine.succeed(f"sed -n 's/^{name}=//p' /etc/csfx/cp.env").strip()


def owner_password():
    return env_value("DATABASE_URL").split("@")[0].rsplit(":", 1)[1]


def cluster_secrets():
    return {
        "jwt": env_value("JWT_SECRET"),
        "owner": owner_password(),
        "superuser": machine.succeed("cat /etc/csfx/patroni-superuser-password"),
        "replication": machine.succeed("cat /etc/csfx/patroni-replication-password"),
        "gateway": machine.succeed("cat /etc/csfx/openbao-secret-id").strip(),
        "registry": machine.succeed("cat /etc/csfx/openbao-registry-secret-id").strip(),
    }


def database_login(role, password, database):
    return f"PGPASSWORD={password} psql -h 127.0.0.1 -p 5432 -U {role} -tAc 'SELECT 1' {database}"


def approle_login(role_id_file, secret_id):
    return (
        f"jq -n --rawfile role {role_id_file} --arg secret {secret_id} "
        "'{role_id: ($role | rtrimstr(\"\\n\")), secret_id: $secret}' "
        f"| curl -sf {OPENBAO_LOGIN} -d @-"
    )


def credential_checks(secrets):
    return [
        database_login("csfx", secrets["owner"], "csfx"),
        database_login("postgres", secrets["superuser"], "postgres"),
        approle_login("/etc/csfx/openbao-role-id", secrets["gateway"]),
        approle_login("/etc/csfx/openbao-registry-role-id", secrets["registry"]),
    ]


def assert_secrets_rotate():
    before = cluster_secrets()
    for check in credential_checks(before):
        machine.succeed(check)
    machine.wait_until_succeeds("csfx-secrets-rotate >&2", timeout=3000)
    after = cluster_secrets()
    unchanged = [name for name, value in before.items() if after[name] == value]
    assert not unchanged, f"secrets were not rotated: {unchanged}"
    for check in credential_checks(before):
        machine.fail(check)
    for check in credential_checks(after):
        machine.succeed(check)
    assert env_value("CSFX_SECRET_KEY") == before["jwt"], "stored provider secrets lost their key"
    assert not env_value("JWT_SECRET_ACCEPTED"), "the previous jwt secret is still accepted"
    gateway = machine.succeed(f"tr '\\0' '\\n' < /proc/$({GATEWAY_PID})/environ")
    assert f"JWT_SECRET={after['jwt']}" in gateway.splitlines(), "the gateway signs with another secret"
    logins = database_login("postgres", after["superuser"], "postgres").replace(
        "SELECT 1", "SELECT count(*) FROM pg_auth_members m JOIN pg_roles r ON r.oid = m.member WHERE r.rolname ~ $re$^csfx_.*_[0-9a-f]{8}$re$"
    )
    assert machine.succeed(logins).strip() == "8", "previous database logins still exist"
    assert_node_healthy()


def dump_diagnostics():
    _, output = machine.execute(
        f"systemctl --failed --no-pager; ls -la /etc/csfx; {DIAGNOSTIC_JOURNAL}"
    )
    machine.log(f"CSFX-DIAGNOSTICS-BEGIN\n{output}\nCSFX-DIAGNOSTICS-END")


def run_with_diagnostics(scenario):
    try:
        scenario()
    except Exception:
        dump_diagnostics()
        raise
