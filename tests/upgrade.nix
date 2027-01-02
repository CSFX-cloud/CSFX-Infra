{ pkgs, previous, current, stockKernel ? false }:

let
  testNode = import ./lib/test-node.nix { inherit stockKernel; };

  upgradeScript = testNode.checks + ''


    import re

    SENTINEL_FILE = "/var/lib/csfx-data/csfx/upgrade-sentinel"


    def timer_services():
        output = machine.succeed("systemctl list-timers --all --no-legend | awk '{print $NF}'")
        return set(output.split())


    def settled_units():
        first = snapshot()
        time.sleep(SETTLE_SECONDS)
        second = snapshot()
        skipped = timer_services()
        return {
            unit: (restarts, kind)
            for unit, (state, restarts, kind) in second.items()
            if state == "active" and first.get(unit) == (state, restarts, kind) and unit not in skipped
        }


    def switch_to_upgraded(baseline):
        status, output = machine.execute(
            "/run/current-system/specialisation/upgraded/bin/switch-to-configuration switch 2>&1"
        )
        assert status in (0, 4), f"switch-to-configuration exited with {status}:\n{output}"
        match = re.search(r"the following units failed: (.*)", output)
        assert status == 0 or match, f"switch failed without failed units:\n{output}"
        failed = set(re.split(r"[,\s]+", match.group(1).strip())) if match else set()
        regressed = failed & set(baseline)
        assert not regressed, f"units from the baseline failed during the switch: {regressed}"


    def assert_stable(baseline):
        now = snapshot()
        broken = {
            unit: now.get(unit)
            for unit, (restarts, kind) in baseline.items()
            if kind != "oneshot"
            if unit not in now or now[unit][0] != "active" or now[unit][1] > restarts
        }
        assert not broken, f"units unstable after upgrade: {broken}"


    def rebase_restarts(baseline):
        booted = snapshot()
        return {
            unit: (booted[unit][1] if unit in booted else restarts, kind)
            for unit, (restarts, kind) in baseline.items()
        }


    def assert_state_intact():
        machine.succeed(f"test \"$(cat {SENTINEL_FILE})\" = sentinel")
        machine.succeed("test -f /var/lib/csfx-data/csfx/.setup-complete")
        machine.succeed("sha256sum -c /root/cp-env.sha256")
        machine.succeed("csfx-etcdctl get /csfx/test/sentinel --print-value-only | grep -x sentinel")
        machine.succeed(f"{HEALTH} | grep -x 204")


    def scenario():
        start_all()
        wait_healthy()
        machine.wait_for_file("/var/lib/csfx-data/csfx/.setup-complete")
        machine.succeed(f"echo sentinel > {SENTINEL_FILE}")
        machine.succeed("sha256sum /etc/csfx/cp.env > /root/cp-env.sha256")
        machine.wait_until_succeeds("csfx-etcdctl put /csfx/test/sentinel sentinel")
        baseline = settled_units()
        assert baseline, "no service was stable before the upgrade"

        machine.succeed("nix-env -p /nix/var/nix/profiles/system --set /run/current-system/specialisation/upgraded")
        switch_to_upgraded(baseline)
        wait_healthy()

        for service in machine.succeed(
            "systemctl list-timers --all --no-legend 'csfx*' | awk '{print $NF}'"
        ).split():
            machine.succeed(f"systemctl start --no-block {service}")
        time.sleep(600)
        assert_stable(baseline)
        assert_state_intact()

        machine.succeed("/nix/var/nix/profiles/system/bin/switch-to-configuration boot")
        machine.shutdown()
        machine.start()
        wait_healthy()
        machine.succeed("readlink /run/current-system | grep -F \"$(readlink -f /nix/var/nix/profiles/system)\"")
        rebooted = rebase_restarts(baseline)
        time.sleep(SETTLE_SECONDS)
        assert_stable(rebooted)
        assert_state_intact()
        assert_node_healthy()


    run_with_diagnostics(scenario)
  '';
in
pkgs.testers.runNixOSTest {
  name = "csfx-upgrade-n1-to-n";
  node.pkgsReadOnly = false;

  nodes.machine = { modulesPath, ... }: {
    imports = testNode.modulesOf previous ++ [ testNode.host ];
    _module.args.versions = testNode.versionsOf previous;

    specialisation.upgraded = {
      inheritParentConfig = false;
      configuration = {
        imports = testNode.modulesOf current ++ [
          testNode.host
          "${modulesPath}/virtualisation/qemu-vm.nix"
          "${modulesPath}/testing/test-instrumentation.nix"
        ];
        nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system;
        _module.args.versions = testNode.versionsOf current;
      };
    };
  };

  testScript = upgradeScript;
}
