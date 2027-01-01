let
  readWrite = prefix: { inherit prefix; access = "readwrite"; };
  read = prefix: { inherit prefix; access = "read"; };
  leader = name: readWrite "/csfx/leaders/${name}";
  networkAddresses = {
    start = "/csfx/ipam/0";
    end = "/csfx/ipam/g";
    access = "readwrite";
  };
in
{
  gateway = [
    (read "")
    (readWrite "/csfx/config/")
    (leader "audit-forward")
    (leader "function-warmer")
    (leader "gateway-reconciler")
    (leader "ingress-sync")
    (leader "managed-services")
    (leader "secret-rotation")
    (readWrite "traefik/")
    (readWrite "/skydns/")
  ];
  updater = [
    (readWrite "/csfx/config/")
    (readWrite "/csfx/updater/")
  ];
  registry = [
    (readWrite "/csfx/ipam/mgmt")
    (readWrite "/csfx/updater/fleet/")
    (read "/csfx/updater/rollout/")
    (read "/csfx/config/")
  ];
  scheduler = [ (leader "scheduler") ];
  volume-manager = [ (leader "volume-manager") ];
  failover-controller = [ (leader "failover-controller") ];
  sdn-controller = [ networkAddresses ];
  object-storage = [ (readWrite "/csfx/object-storage/") ];
  patroni = [ (readWrite "/service/csfx/") ];
  traefik = [ (read "traefik") ];
  coredns = [ (read "/skydns") ];
}
