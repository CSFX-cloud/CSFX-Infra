let
  readWrite = prefix: { inherit prefix; access = "readwrite"; };
  read = prefix: { inherit prefix; access = "read"; };
  leaders = readWrite "/csfx/leaders/";
in
{
  gateway = [
    (read "")
    (readWrite "/csfx/config/")
    leaders
    (readWrite "traefik/")
    (readWrite "/skydns/")
  ];
  updater = [
    (readWrite "/csfx/config/")
    (readWrite "/csfx/updater/")
  ];
  registry = [
    (readWrite "/csfx/ipam/")
    (readWrite "/csfx/updater/fleet/")
    (read "/csfx/updater/rollout/")
    (read "/csfx/config/")
  ];
  scheduler = [ leaders ];
  volume-manager = [ leaders ];
  failover-controller = [ leaders ];
  sdn-controller = [ (readWrite "/csfx/ipam/") ];
  object-storage = [ leaders (readWrite "/csfx/object-storage/") ];
  patroni = [ (readWrite "/service/csfx/") ];
  traefik = [ (read "traefik") ];
  coredns = [ (read "/skydns") ];
}
