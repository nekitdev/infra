{ lib, ... }:

let
  ref = expression: "\${${expression}}";

  convert = builtins.replaceStrings [ "." ] [ "_" ];

  bucket = "nekit-infra-state";

  tunnel = "nekit-infra";

  secret_length = 32;

  name = "pi";

  # GENERAL SETUP

  accountId = ref "var.account_id";

  tunnelId = ref "cloudflare_zero_trust_tunnel_cloudflared.${tunnel}.id";

  # TUNNEL SETUP

  routes = {
    # matrix
    "matrix.nekit.dev" = {
      zone = "nekit.dev";
      port = 6167;
    };
    # site
    "nekit.dev" = {
      zone = "nekit.dev";
      port = 30042;
    };
    # battery service
    "battery.nekit.dev" = {
      zone = "nekit.dev";
      port = 30013;
    };
    # static files
    "serve.nekit.dev" = {
      zone = "nekit.dev";
      port = 30069;
    };
    # personal service
    "me.nekit.dev" = {
      zone = "nekit.dev";
      port = 30000;
    };
    # jiyu
    "jiyu.sh" = {
      zone = "jiyu.sh";
      port = 30142;
    };
    # jiyu install
    "install.jiyu.sh" = {
      zone = "jiyu.sh";
      port = 30113;
    };
    # lyrichar
    "lyrichar.app" = {
      zone = "lyrichar.app";
      port = 31042;
    };
    # lyrichar app
    "open.lyrichar.app" = {
      zone = "lyrichar.app";
      port = 31069;
    };
    # lyrichar api
    "api.lyrichar.app" = {
      zone = "lyrichar.app";
      port = 31013;
    };
  };

  # ZONES SETUP

  uniqueZones = lib.unique (lib.mapAttrsToList (_: route: route.zone) routes);

  zone =
    name:
    lib.nameValuePair (convert name) {
      filter = {
        inherit name;

        account.id = accountId;
      };
    };

  zones = builtins.listToAttrs (map zone uniqueZones);

  # INGRESS SETUP

  service =
    hostname: route:
    let
      port = toString route.port;
    in
    {
      inherit hostname;
      service = "http://${name}:${port}";
    };

  catchAll = {
    service = "http_status:503";
  };

  services = lib.mapAttrsToList service routes;

  ingress = services ++ [ catchAll ];

  # DNS SETUP

  zoneId = zone: ref "data.cloudflare_zone.${convert zone}.zone_id";

  dnsRecord =
    name: route:
    lib.nameValuePair (convert name) {
      zone_id = zoneId route.zone;

      inherit name;

      type = "CNAME";

      content = "${tunnelId}.cfargotunnel.com";

      proxied = true;

      # automatic ttl
      ttl = 1;
    };

  dnsRecords = lib.mapAttrs' dnsRecord routes;
in
{
  terraform = {
    required_providers = {
      cloudflare = {
        source = "cloudflare/cloudflare";
        version = "~> 5";
      };

      random.source = "hashicorp/random";
    };
  };

  # state in cloudflare r2
  backend.s3 = {
    inherit bucket;

    key = "terraform.tfstate";

    region = "auto";

    # lock object in the bucket itself
    use_lockfile = true;

    # r2 is s3-compatible, but not aws
    skip_credentials_validation = true;
    skip_region_validation = true;
  };

  provider.cloudflare = { };

  variable.account_id = {
    description = "Cloudflare account ID.";
    type = "string";
  };

  # ZONES

  data.cloudflare_zone = zones;

  # TUNNEL

  resource.random_bytes.tunnel_secret.length = secret_length;

  resource.cloudflare_zero_trust_tunnel_cloudflared.${tunnel} = {
    account_id = accountId;
    name = tunnel;

    config_src = "cloudflare";
    tunnel_secret = ref "random_bytes.tunnel_secret.base64";
  };

  resource.cloudflare_zero_trust_tunnel_cloudflared_config.${tunnel} = {
    account_id = accountId;
    tunnel_id = tunnelId;

    config = {
      inherit ingress;
    };
  };

  data.cloudflare_zero_trust_tunnel_cloudflared_token.${tunnel} = {
    account_id = accountId;
    tunnel_id = tunnelId;
  };

  # DNS

  resource.cloudflare_dns_record = dnsRecords;

  # OUTPUTS

  output.tunnel_token = {
    description = "Token for `cloudflared tunnel run` on the server.";

    value = ref "data.cloudflare_zero_trust_tunnel_cloudflared_token.${tunnel}.token";

    sensitive = true;
  };
}
