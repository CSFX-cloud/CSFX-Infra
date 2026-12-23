{
  csfxGuestKernel = {
    version = "6.1.196";
    url = "https://cdn.kernel.org/pub/linux/kernel/v6.x/linux-6.1.196.tar.xz";
    sha256 = "b344a808ebdd09b5fe3395c21f26b11db7579f3d424e2688e49b75d93d202e5c";
    baseConfig = {
      amd64 = {
        url = "https://s3.amazonaws.com/spec.ccfc.min/firecracker-ci/v1.9/x86_64/vmlinux-6.1.102.config";
        sha256 = "6d09ac0e4ecfc14220aff063f3804cf5bd2d455cd3b41693f789b6243d2f4e3a";
      };
      arm64 = {
        url = "https://s3.amazonaws.com/spec.ccfc.min/firecracker-ci/v1.9/aarch64/vmlinux-6.1.102.config";
        sha256 = "b689ff7f2717d0d113874d5c051ca872dd2de27cc5dbe34816076ad2876f84dd";
      };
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
    version = "0.2.2-alpha.1087";
    agent = {
      amd64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-agent-amd64";
        sha256 = "f04d58821c9c4d2fb4d1d730c3a3b4ccd8b06aa3729b29d9f2d506ac64fbf177";
      };
      arm64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-agent-arm64";
        sha256 = "4d76cf6b993b08216aa3af648270649e30e3e79789472a222e04d5247e25c9a9";
      };
    };
    guestInit = {
      amd64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-guest-init-amd64";
        sha256 = "fb6d179266eb92d32c93c89b5665d2e1c141876c2bcc06434ff7c17e442e690f";
      };
      arm64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-guest-init-arm64";
        sha256 = "952e0d4634884fc417e2cdc75e67ce206c2b04e615f7ddbcc43391ecc7718bd1";
      };
    };
    controlPlane = {
      migrate = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-csfx-migrate-amd64";
          sha256 = "c489a08c3308eac26c8af5374f720553797e7b85cc2193fb69a9733a44c50cc7";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-csfx-migrate-arm64";
          sha256 = "ba623d283e6917e518fed8cce54a5bb16aac4b9fc628bf370003e2646f6c0628";
        };
      };
      api-gateway = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-api-gateway-amd64";
          sha256 = "b3f332c14521ffe5624bce97c38b88ea7d6027f77372e18d1ed02fff3e93544f";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-api-gateway-arm64";
          sha256 = "af518a91f4a91bc80d3f2e139f0a89c6e385ea3d05f49ec181996a7e5fa8c644";
        };
      };
      registry = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-registry-amd64";
          sha256 = "c3e5673fcd2db2a3009f3c1b3cded5e2577ef495c9b348b8b41b1346825fcbf0";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-registry-arm64";
          sha256 = "e25152dbdcb12d325cfcad858687cec1943325181b1f2cd26e87fdbec6c64353";
        };
      };
      scheduler = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-scheduler-amd64";
          sha256 = "468804a713f124961e96e3ac9087e5872358e3a6b0ce00ce2c4a2571844485c0";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-scheduler-arm64";
          sha256 = "9d2a186ee1fb6a0613d5decf2710333a667db6e962fb6fbfe07e5a5e0bc68573";
        };
      };
      volume-manager = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-volume-manager-amd64";
          sha256 = "896c98707fa496477865f368d3df1efe84c873e75ad84015c889edd756f1cea6";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-volume-manager-arm64";
          sha256 = "5ab722eb00d03b7848b4307f15dfb070c46ca456c1db3c973730ea72bbfd5ee6";
        };
      };
      failover-controller = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-failover-controller-amd64";
          sha256 = "8d18f8a8de535872eeb967d46209df1217655f17c6543c9249d7832ca8775701";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-failover-controller-arm64";
          sha256 = "b57529ea662d6e60ea86275aab824d28d38bb6184dce342475fc951ee4eba8bf";
        };
      };
      sdn-controller = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-sdn-controller-amd64";
          sha256 = "d022a2200d46b2c1e48a370849c13c71a4277ce3b8771787cf7b3557df7a73b9";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-sdn-controller-arm64";
          sha256 = "fca80538a56caf4aa93f8fe95c291212f51a545ee37be4dea8dbaf5ffd43a807";
        };
      };
      object-storage = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-object-storage-amd64";
          sha256 = "c9d696f2abc38d8f54255d5095ce8612636480c0150704deb2adab42a4b284df";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-object-storage-arm64";
          sha256 = "60fd66734f20dc622ce0aada9bc96e1b5621c8c44d3cf11008f2efc2d828fe46";
        };
      };
      site-builder = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-site-builder-amd64";
          sha256 = "94f182e8d340ca3ba355994d296610f245250a7954f251bb995c45f28cdcdfd4";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-cp-site-builder-arm64";
          sha256 = "98ba076f3fe2027d0511eafee829f575a95a7abd2fb0e31fb6917aa688875e69";
        };
      };
      csfx-updater = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-updater-amd64";
          sha256 = "ab3341941d0df7ed6c373cf1b92842756728fc950c73a4e443b2fabd1aa9e5fa";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-updater-arm64";
          sha256 = "df8461bfbbe8e7682e688f1086a5d7952d8019dcb9b056ade626de0a4d291b34";
        };
      };
    };
    frontend = {
      url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1087/csfx-frontend.tar.gz";
      sha256 = "7e4d056a08bfb8d4bf6c696b5b467a6853f384471475111c13a157cfc6b8bd84";
    };
  };
}
