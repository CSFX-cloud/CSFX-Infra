import time

PKI_ISOLATION = "csfx-pki-isolation"
SSH_TRUST_ISOLATION = "csfx-ssh-trust-isolation"
SSH_USER_CA = "/var/lib/csfx-ssh/user-ca.pub"
HEALTH = "curl -sk -o /dev/null -w '%{http_code}' https://localhost:8000/api/public-key"
SETTLE_SECONDS = 60
FAILED_GRACE_SECONDS = 120
FAILED_POLL_SECONDS = 5
AGENT_CONFIG = "/var/lib/csfx-agent/config.json"
OPENBAO_MATERIAL = "/etc/csfx/ca.crt /etc/csfx/openbao-init.json /etc/csfx/openbao-*-client.crt"
CONSOLE_HELPER = "$(grep -o '/nix/store/[^ ]*-csfx-console-helper' /etc/sudoers | head -n 1)"
DIAGNOSTIC_JOURNAL = "journalctl -b --no-pager -o short-monotonic -n 400 -u 'csfx-*' -u etcd -u patroni"


def wait_healthy():
    machine.wait_until_succeeds(f"{HEALTH} | grep -E '^(200|401)$'", timeout=900)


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


def assert_node_healthy():
    machine.wait_for_unit("csfx-cp-ready.service", timeout=1200)
    wait_healthy()
    machine.wait_for_file(AGENT_CONFIG, timeout=600)
    looping = restarting_units()
    assert not looping, f"units restart in a loop: {looping}"
    assert_no_failed_units()
    assert_openbao_material()
    machine.succeed(PKI_ISOLATION)
    machine.succeed(f"{CONSOLE_HELPER} diagnose-summary")


def assert_agent_cannot_open_ssh():
    machine.wait_for_file(SSH_USER_CA, timeout=300)
    machine.succeed(SSH_TRUST_ISOLATION)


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
