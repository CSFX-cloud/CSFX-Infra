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
    version = "0.2.2-alpha.1085";
    agent = {
      amd64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-agent-amd64";
        sha256 = "a2f094bea080fad164032b19f11f7353d6af0e83fef947be8eef0fe8dc9d0558";
      };
      arm64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-agent-arm64";
        sha256 = "7f65d5bc676d6f685e59e59ff810137651645beb01c8e3e32be67181ae82c633";
      };
    };
    guestInit = {
      amd64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-guest-init-amd64";
        sha256 = "fb6d179266eb92d32c93c89b5665d2e1c141876c2bcc06434ff7c17e442e690f";
      };
      arm64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-guest-init-arm64";
        sha256 = "952e0d4634884fc417e2cdc75e67ce206c2b04e615f7ddbcc43391ecc7718bd1";
      };
    };
    controlPlane = {
      migrate = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-csfx-migrate-amd64";
          sha256 = "846914c60c5afab9d4954e71279bd58aae91769c91621b02ec02cc1b26fca7e8";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-csfx-migrate-arm64";
          sha256 = "6404ec1fcfc953e8af83833f516b1b67f89ed4beb0c151a81b9f0c0687af5b79";
        };
      };
      api-gateway = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-api-gateway-amd64";
          sha256 = "dda87b059ed1189befbe52ee7c6de877d77e4117ce5ab15e44b7a2a5ddeea821";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-api-gateway-arm64";
          sha256 = "ad2a6024f4bba91c9b8188ae33bd93fc3456ff09b4cb0ce972e4e993d7121a88";
        };
      };
      registry = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-registry-amd64";
          sha256 = "c3e5673fcd2db2a3009f3c1b3cded5e2577ef495c9b348b8b41b1346825fcbf0";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-registry-arm64";
          sha256 = "e25152dbdcb12d325cfcad858687cec1943325181b1f2cd26e87fdbec6c64353";
        };
      };
      scheduler = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-scheduler-amd64";
          sha256 = "3a14da9915f5dc846339063f598fe2171c884ac70f0a3fa015f9ada6cec03e78";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-scheduler-arm64";
          sha256 = "7ab6be2b3f4e144e003884c434e01e5343fff9a84f1b461c4a33229da451dc9e";
        };
      };
      volume-manager = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-volume-manager-amd64";
          sha256 = "896c98707fa496477865f368d3df1efe84c873e75ad84015c889edd756f1cea6";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-volume-manager-arm64";
          sha256 = "5ab722eb00d03b7848b4307f15dfb070c46ca456c1db3c973730ea72bbfd5ee6";
        };
      };
      failover-controller = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-failover-controller-amd64";
          sha256 = "8d18f8a8de535872eeb967d46209df1217655f17c6543c9249d7832ca8775701";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-failover-controller-arm64";
          sha256 = "b57529ea662d6e60ea86275aab824d28d38bb6184dce342475fc951ee4eba8bf";
        };
      };
      sdn-controller = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-sdn-controller-amd64";
          sha256 = "d022a2200d46b2c1e48a370849c13c71a4277ce3b8771787cf7b3557df7a73b9";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-sdn-controller-arm64";
          sha256 = "fca80538a56caf4aa93f8fe95c291212f51a545ee37be4dea8dbaf5ffd43a807";
        };
      };
      object-storage = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-object-storage-amd64";
          sha256 = "c9d696f2abc38d8f54255d5095ce8612636480c0150704deb2adab42a4b284df";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-object-storage-arm64";
          sha256 = "60fd66734f20dc622ce0aada9bc96e1b5621c8c44d3cf11008f2efc2d828fe46";
        };
      };
      site-builder = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-site-builder-amd64";
          sha256 = "651b1d8692ce040857ef842b5e204d9d291e020fad21c415f4d40ec9c71c98f5";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-cp-site-builder-arm64";
          sha256 = "a2ffd85ae39ae6cb66cedf044cabd0733323853d8321d2de884cff5233d79997";
        };
      };
      csfx-updater = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-updater-amd64";
          sha256 = "00e05016d78c1b3edde48614cd72317c1235e9691c42fa663e23b2645b09e160";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-updater-arm64";
          sha256 = "d0c00209e724a5a8c4d97573876e9df429456d1cc9aeab06f323f8c4b71dd19c";
        };
      };
    };
    frontend = {
      url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1085/csfx-frontend.tar.gz";
      sha256 = "6ef65ff3002057864b776545701eaf0b28757109d16417959ad20c52321369ee";
    };
  };
}
