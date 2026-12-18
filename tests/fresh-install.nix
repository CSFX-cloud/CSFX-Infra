{ pkgs, node }:

let
  testNode = import ./lib/test-node.nix { inherit pkgs; };
in
pkgs.testers.runNixOSTest {
  name = "csfx-fresh-install";
  node.pkgsReadOnly = false;

  nodes.machine = {
    imports = testNode.modulesOf node ++ [ testNode.host ];
    _module.args.versions = testNode.versionsOf node;
  };

  testScript = testNode.checks + ''


    def scenario():
        start_all()
        assert_node_healthy()
        machine.shutdown()
        machine.start()
        assert_node_healthy()


    run_with_diagnostics(scenario)
  '';
}
