{ pkgs }:

let
  directory = "/etc/csfx/etcd-client";
  endpoint = "https://127.0.0.1:2379";

  ctl = pkgs.writeShellScriptBin "csfx-etcdctl" ''
    exec ${pkgs.etcd}/bin/etcdctl --endpoints=${endpoint} \
      --cacert=${directory}/ca.crt --cert=${directory}/root.crt --key=${directory}/root.key "$@"
  '';

  credentials = user: [
    "etcd-ca.crt:${directory}/ca.crt"
    "etcd.crt:${directory}/${user}.crt"
    "etcd.key:${directory}/${user}.key"
  ];

  credentialPath = unit: name: "/run/credentials/${unit}.service/${name}";

  serviceUsers = {
    csfx-api-gateway = "gateway";
    csfx-registry = "registry";
    csfx-scheduler = "scheduler";
    csfx-volume-manager = "volume-manager";
    csfx-failover-controller = "failover-controller";
    csfx-sdn-controller = "sdn-controller";
    csfx-object-storage = "object-storage";
  };
in
{
  inherit directory endpoint credentials credentialPath serviceUsers;

  etcdctl = "${ctl}/bin/csfx-etcdctl";
  etcdctlPackage = ctl;

  environment = unit: {
    ETCD_CA_FILE = credentialPath unit "etcd-ca.crt";
    ETCD_CERT_FILE = credentialPath unit "etcd.crt";
    ETCD_KEY_FILE = credentialPath unit "etcd.key";
  };
}
