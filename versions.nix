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
  siteBuilderImage = "ghcr.io/csfx-cloud/csfx-site-builder@sha256:fd67882c112f99cb5eecddce1f850fedfa5d832206e06b4ab861a37db2a95138";
  postgresNodeImages = {
    "17" = "ghcr.io/csfx-cloud/csfx-postgres-node@sha256:1050664c525915f3008069477ce1408fc06bbef49ffca2fa6061ed409187d706";
    "18" = "ghcr.io/csfx-cloud/csfx-postgres-node@sha256:f5c7eaee13dba3783f6ced398cd924283ac22a0af3e6a94aa26e4fc7b5c87a1e";
  };
  csfx = {
    version = "0.2.2-alpha.1090";
    agent = {
      amd64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-agent-amd64";
        sha256 = "54e16746c866365c90e68d7de4d15b1d20ea522aeac15c45785e2223632ae6b8";
      };
      arm64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-agent-arm64";
        sha256 = "7c9fff0e72935c01902fda8bdb2b82a36fc467e9f8ff7c760dc4dbc1d839e967";
      };
    };
    guestInit = {
      amd64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-guest-init-amd64";
        sha256 = "125d17935ff7ab260b1909dc2f6b8791c8bca12a3ebe24aa6cbeee92016d4f4f";
      };
      arm64 = {
        url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-guest-init-arm64";
        sha256 = "b303b3b8ec8ffe32ab5566216f88e16c56ba8030d608d22269feb0adbc903b5c";
      };
    };
    controlPlane = {
      migrate = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-csfx-migrate-amd64";
          sha256 = "0cd813d6c0152fef3e87412740a91eabe05b406baa934d2c42d259af743c6e77";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-csfx-migrate-arm64";
          sha256 = "b931c9af22ac73c5b5b84f419c1618c33c6488539521df267de0cb54b7b4f735";
        };
      };
      api-gateway = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-api-gateway-amd64";
          sha256 = "c60cc144e4cd4723e916ba38b235f9c2e6fab54b2f6b90af18503453c02472d9";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-api-gateway-arm64";
          sha256 = "fc09e0b055c66f13c619bca01098d90595335d3ebd86dc7c16f9ac8bbf61143f";
        };
      };
      registry = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-registry-amd64";
          sha256 = "94bbcaac8a29a18e900b373c4088135f71263f015b2a704eebe3a58d86fe509f";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-registry-arm64";
          sha256 = "7a60ffece71aa5b484ff8b5b5f6d97bc0bc70ce9a710330bf2d80c80c9f3eb01";
        };
      };
      scheduler = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-scheduler-amd64";
          sha256 = "d2d291ece8091f645de62b3daa009d0378235c90ee70ae322843a787ddccfc04";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-scheduler-arm64";
          sha256 = "ccfff225aa8eee379fc0883c27b18211ae74058070736e01bc4bcd97e358f86e";
        };
      };
      volume-manager = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-volume-manager-amd64";
          sha256 = "b4e89ae4520197f24ceafd1ee4b850b8c413ffbdb77d8c64bbe67441400f2370";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-volume-manager-arm64";
          sha256 = "9138c98a9e15ded99d7e010a29c688b2e486f22036b180187f5efe1c0d437c9b";
        };
      };
      failover-controller = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-failover-controller-amd64";
          sha256 = "f8b8dd6b2d4e8dcb7233b8a008dde4a21a096d1217aba8ca3c83d248defa75c5";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-failover-controller-arm64";
          sha256 = "b65ed2e733f06e5a22b7453ee222ef578a58529cd914899ea4994fa5a1296657";
        };
      };
      sdn-controller = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-sdn-controller-amd64";
          sha256 = "83af32723f340eee871f73a87d52b611f360226383455b44780e9cdf8196a661";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-sdn-controller-arm64";
          sha256 = "0ee27facf3b48903914fc45254c672f8c6b6284bdf7eccd817450f40b69132d2";
        };
      };
      object-storage = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-object-storage-amd64";
          sha256 = "eb2f6b52bf9c204ce1a59464d1eb6697507970451ee9d6aa000915d8c4fcb2d1";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-object-storage-arm64";
          sha256 = "19d42616d8d4284bd9e3ab6650e958f812b0904462c95f4df1cef98bec337f0b";
        };
      };
      site-builder = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-site-builder-amd64";
          sha256 = "5e6bdd637d3e913942668dd348ccfe80af9a5989f91f78d52a2384402ba8bae1";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-cp-site-builder-arm64";
          sha256 = "3ae19b5525bf6e0ae578f143a6a646c0af91e2688e7595f3d43c90c7b3de9dd9";
        };
      };
      csfx-updater = {
        amd64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-updater-amd64";
          sha256 = "45bbaf3defa1f9ecb3a4997b310d8358a38104d14198d9ec2b5c58af817e904b";
        };
        arm64 = {
          url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-updater-arm64";
          sha256 = "f0a8d231aac1295dd0e72559c4716480b4bfdbd96774782670bb80e83558088f";
        };
      };
    };
    frontend = {
      url = "https://github.com/CSFX-cloud/CSFX-Core/releases/download/v0.2.2-alpha.1090/csfx-frontend.tar.gz";
      sha256 = "902f1ca73bd40e81fb3634c198e661918a706af6b8bd0fe2d3a3b92e1a8c0127";
    };
  };
}
