{
  firecrackerGuestKernel = {
    amd64 = {
      url = "https://s3.amazonaws.com/spec.ccfc.min/firecracker-ci/v1.9/x86_64/vmlinux-6.1.102";
      sha256 = "3b6e45c66d1b66d4fb0a1528107abbe890972f94e902bafe85fdf5108288c575";
    };
    arm64 = {
      url = "https://s3.amazonaws.com/spec.ccfc.min/firecracker-ci/v1.9/aarch64/vmlinux-6.1.102";
      sha256 = "aee80c3ab9bc2d32f4c00de8ddf919c200359a400aae7c4710e8bc8ad438e1c4";
    };
  };
  firecracker = {
    amd64 = {
      url = "https://github.com/firecracker-microvm/firecracker/releases/download/v1.13.2/firecracker-v1.13.2-x86_64.tgz";
      hash = "sha256-pts7RR9QDf2CmJRH/r9Utci7iSnk7nx/hKlpXxMNpUc=";
    };
    arm64 = {
      url = "https://github.com/firecracker-microvm/firecracker/releases/download/v1.13.2/firecracker-v1.13.2-aarch64.tgz";
      hash = "sha256-pkwLkTspuOpLWZDsuUqSy3y064UAFbaaoWgNJdnLQb8=";
    };
  };
  siteBuilderImage = "ghcr.io/csfx-cloud/csfx-site-builder@sha256:e260f46e1437669eb3979d2151a472ee89741b35a290a090c17e75e1326dd4ea";
  csfx = {
    version = "0.2.2-alpha.1084";
    agent = {
      amd64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-agent-amd64";
        sha256 = "cdfbfcffad01f228e7a26089ef4232f0ffa2b034108ea87eb4e0ac0790dfe385";
      };
      arm64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-agent-arm64";
        sha256 = "3ca503a051f369316e1151cf3e1206ac27c1d52dfb969c0c3ec44af98b1e058b";
      };
    };
    guestInit = {
      amd64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-guest-init-amd64";
        sha256 = "fb6d179266eb92d32c93c89b5665d2e1c141876c2bcc06434ff7c17e442e690f";
      };
      arm64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-guest-init-arm64";
        sha256 = "952e0d4634884fc417e2cdc75e67ce206c2b04e615f7ddbcc43391ecc7718bd1";
      };
    };
    controlPlane = {
      migrate = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-csfx-migrate-amd64";
          sha256 = "1ee2af02c6ae48f9faa42a3539986e1db1498e3b63f1447fc6bf7691b3c47c9f";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-csfx-migrate-arm64";
          sha256 = "f5d5ca1a1ed979a222111517ce16cf99167b44ba553a43ccdd9ef7812d6d313a";
        };
      };
      api-gateway = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-api-gateway-amd64";
          sha256 = "74d994fe344a7e38258a2b82d0e7d20e584d75c17eb16804ed4ef3740b59ea68";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-api-gateway-arm64";
          sha256 = "fc5124c019cc079888b4786137acc2495b244efa86de9fe7b98997585b686317";
        };
      };
      registry = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-registry-amd64";
          sha256 = "c3e5673fcd2db2a3009f3c1b3cded5e2577ef495c9b348b8b41b1346825fcbf0";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-registry-arm64";
          sha256 = "e25152dbdcb12d325cfcad858687cec1943325181b1f2cd26e87fdbec6c64353";
        };
      };
      scheduler = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-scheduler-amd64";
          sha256 = "3a14da9915f5dc846339063f598fe2171c884ac70f0a3fa015f9ada6cec03e78";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-scheduler-arm64";
          sha256 = "7ab6be2b3f4e144e003884c434e01e5343fff9a84f1b461c4a33229da451dc9e";
        };
      };
      volume-manager = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-volume-manager-amd64";
          sha256 = "896c98707fa496477865f368d3df1efe84c873e75ad84015c889edd756f1cea6";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-volume-manager-arm64";
          sha256 = "5ab722eb00d03b7848b4307f15dfb070c46ca456c1db3c973730ea72bbfd5ee6";
        };
      };
      failover-controller = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-failover-controller-amd64";
          sha256 = "aebaa320ab9891773a72f13c75630441b7891137906e57dbd53eda9c08e55059";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-failover-controller-arm64";
          sha256 = "615ecbf1517aead2926290530bee29c888308841c1e50d0a7e3cd90f91d8201a";
        };
      };
      sdn-controller = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-sdn-controller-amd64";
          sha256 = "d022a2200d46b2c1e48a370849c13c71a4277ce3b8771787cf7b3557df7a73b9";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-sdn-controller-arm64";
          sha256 = "fca80538a56caf4aa93f8fe95c291212f51a545ee37be4dea8dbaf5ffd43a807";
        };
      };
      object-storage = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-object-storage-amd64";
          sha256 = "c9d696f2abc38d8f54255d5095ce8612636480c0150704deb2adab42a4b284df";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-object-storage-arm64";
          sha256 = "60fd66734f20dc622ce0aada9bc96e1b5621c8c44d3cf11008f2efc2d828fe46";
        };
      };
      site-builder = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-site-builder-amd64";
          sha256 = "651b1d8692ce040857ef842b5e204d9d291e020fad21c415f4d40ec9c71c98f5";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-cp-site-builder-arm64";
          sha256 = "a2ffd85ae39ae6cb66cedf044cabd0733323853d8321d2de884cff5233d79997";
        };
      };
      csfx-updater = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-updater-amd64";
          sha256 = "00e05016d78c1b3edde48614cd72317c1235e9691c42fa663e23b2645b09e160";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-updater-arm64";
          sha256 = "d0c00209e724a5a8c4d97573876e9df429456d1cc9aeab06f323f8c4b71dd19c";
        };
      };
    };
    frontend = {
      url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1084/csfx-frontend.tar.gz";
      sha256 = "1e22ebf317772c59b53202107a9b5d7a2140f3184bcec1d0ae7363f5efc30f7a";
    };
  };
}
