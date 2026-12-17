{
  firecrackerGuestKernel = {
    amd64 = {
      url    = "https://s3.amazonaws.com/spec.ccfc.min/firecracker-ci/v1.9/x86_64/vmlinux-6.1.102";
      sha256 = "3b6e45c66d1b66d4fb0a1528107abbe890972f94e902bafe85fdf5108288c575";
    };
    arm64 = {
      url    = "https://s3.amazonaws.com/spec.ccfc.min/firecracker-ci/v1.9/aarch64/vmlinux-6.1.102";
      sha256 = "aee80c3ab9bc2d32f4c00de8ddf919c200359a400aae7c4710e8bc8ad438e1c4";
    };
  };
  firecracker = {
    amd64 = {
      url  = "https://github.com/firecracker-microvm/firecracker/releases/download/v1.13.2/firecracker-v1.13.2-x86_64.tgz";
      hash = "sha256-pts7RR9QDf2CmJRH/r9Utci7iSnk7nx/hKlpXxMNpUc=";
    };
    arm64 = {
      url  = "https://github.com/firecracker-microvm/firecracker/releases/download/v1.13.2/firecracker-v1.13.2-aarch64.tgz";
      hash = "sha256-pkwLkTspuOpLWZDsuUqSy3y064UAFbaaoWgNJdnLQb8=";
    };
  };
  siteBuilderImage = "ghcr.io/csfx-cloud/csfx-site-builder@sha256:e260f46e1437669eb3979d2151a472ee89741b35a290a090c17e75e1326dd4ea";
  csfx = {
    version = "0.2.2-alpha.1081";
    agent = {
      amd64 = {
        url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-agent-amd64";
        sha256 = "ec94d7177de5c2429cb57bc9d914f5ab8d7f2c59d2e5843dc6b91c9a93d11509";
      };
      arm64 = {
        url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-agent-arm64";
        sha256 = "5e797dfe4e62ab369017e16126206626c82a3ff8e3fb05e9a18d39cbfd607954";
      };
    };
    guestInit = {
      amd64 = {
        url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-guest-init-amd64";
        sha256 = "fb6d179266eb92d32c93c89b5665d2e1c141876c2bcc06434ff7c17e442e690f";
      };
      arm64 = {
        url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-guest-init-arm64";
        sha256 = "952e0d4634884fc417e2cdc75e67ce206c2b04e615f7ddbcc43391ecc7718bd1";
      };
    };
    controlPlane = {
      migrate = {
        amd64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-csfx-migrate-amd64";
          sha256 = "1ee2af02c6ae48f9faa42a3539986e1db1498e3b63f1447fc6bf7691b3c47c9f";
        };
        arm64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-csfx-migrate-arm64";
          sha256 = "f5d5ca1a1ed979a222111517ce16cf99167b44ba553a43ccdd9ef7812d6d313a";
        };
      };
      api-gateway = {
        amd64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-api-gateway-amd64";
          sha256 = "1beccd5d82d50e9ce8c8d721511da4d37bcf25e793c79521c06611572952f163";
        };
        arm64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-api-gateway-arm64";
          sha256 = "4321e93d355df6a149a66854943efcb8c07321575c4b555a9280a5e137736a74";
        };
      };
      registry = {
        amd64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-registry-amd64";
          sha256 = "bef1b0b8afe33f1b86cccdfcf89d168e741ca4edc6329ef6f9cdbb4d26d4561c";
        };
        arm64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-registry-arm64";
          sha256 = "4eb3c837404f556d1f5c6edfd0efca665c8641e348851d8427e3026b3b455520";
        };
      };
      scheduler = {
        amd64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-scheduler-amd64";
          sha256 = "78c4b1c4a85152e348eee73e80a400ba5b87bb002cd26766edd53a1360381899";
        };
        arm64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-scheduler-arm64";
          sha256 = "038beee5c7ecfd058b8b68ea45a54921ec14bc439aa7ca48ca057848260d67be";
        };
      };
      volume-manager = {
        amd64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-volume-manager-amd64";
          sha256 = "9f64b678c48a2eb7be941487b2273ee053b3eb800832a0d781180e432b2dfb46";
        };
        arm64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-volume-manager-arm64";
          sha256 = "b974092f7206dc31011096276102c6e5d634a03ef8f327c54d15fd103a05ee68";
        };
      };
      failover-controller = {
        amd64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-failover-controller-amd64";
          sha256 = "3129c0825aea4f95daca47cbd2993071143cd9b444f91faed65e66e687bfe3ee";
        };
        arm64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-failover-controller-arm64";
          sha256 = "a76fe2859a7b037e816708be0001f7e4217e754b97db223a3a796193f60a9899";
        };
      };
      sdn-controller = {
        amd64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-sdn-controller-amd64";
          sha256 = "863a6332d388d6498db7208136e6231fc73eea0a71812bb28b3564ef5b589f68";
        };
        arm64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-sdn-controller-arm64";
          sha256 = "4b349ef37b06a41d5971d81a75d850f66163a1208a691f7ee8510b6895bc0e92";
        };
      };
      object-storage = {
        amd64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-object-storage-amd64";
          sha256 = "8a7fc515e4d81c6a6e075e295791420f12c85fa69a856bc68c842c3951859511";
        };
        arm64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-object-storage-arm64";
          sha256 = "07aa870cc36a1df24b5bcedad013326aaa21d7dd4dd0e88face6a5930adea4cb";
        };
      };
      site-builder = {
        amd64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-site-builder-amd64";
          sha256 = "2e4fe1c181a982b2b20c4d31c9b5ecc81d42653ba94f9c085759de0c703e94ee";
        };
        arm64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-cp-site-builder-arm64";
          sha256 = "cf194c0e21913fe103fcb19ab35916029dec94063a6c61cd807c0143b5525b49";
        };
      };
      csfx-updater = {
        amd64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-updater-amd64";
          sha256 = "00e05016d78c1b3edde48614cd72317c1235e9691c42fa663e23b2645b09e160";
        };
        arm64 = {
          url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-updater-arm64";
          sha256 = "d0c00209e724a5a8c4d97573876e9df429456d1cc9aeab06f323f8c4b71dd19c";
        };
      };
    };
    frontend = {
      url    = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1081/csfx-frontend.tar.gz";
      sha256 = "09e890ac208084d12617ec56c0dc49ea7ba0a2c79d66a5742f3cc63910bc806b";
    };
  };
}
