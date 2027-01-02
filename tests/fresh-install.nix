{ pkgs, node, stockKernel ? false }:

let
  testNode = import ./lib/test-node.nix { inherit stockKernel; };
in
pkgs.testers.runNixOSTest {
  name = "csfx-fresh-install";
  node.pkgsReadOnly = false;

  nodes.machine = {
    imports = testNode.modulesOf node ++ [ testNode.host ];
    _module.args.versions = testNode.versionsOf node;
    virtualisation.tpm.enable = true;
  };

  testScript = testNode.checks + ''


    def scenario():
        start_all()
        assert_node_healthy()
        assert_agent_cannot_open_ssh()
        assert_secrets_rotate()
        machine.shutdown()
        machine.start()
        assert_node_healthy()


    run_with_diagnostics(scenario)
  '';
}
