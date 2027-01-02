function(input=import 'defaultInput.libsonnet')
  local chart = (import 'images.libsonnet').helm.emqx;
  local valkey = import 'lib/utils/valkey.libsonnet';
  local k8s = import 'k8s.libsonnet';

  local cnpgConfig = import 'argocd/applications/postgres/cnpg/config.libsonnet';

  local name = 'emqx';
  local namespace = 'emqx';
  local configName = 'emqx-config';
  local domain = 'emqx.%s' % input.globals.config.domain;
  local valkeySecretName = '%s-valkey' % name;
  local valkeyName = '%s-valkey-auth' % name;

  local secretName = 'emqx-secret';
  k8s.secret.secretStoreKubernetes('%s-store' % name, namespace) +
  valkey.newWithData(valkeyName, namespace, valkeySecretName)
  +
  [
    k8s.v1.namespace(namespace),
    k8s.db.database(name, namespace),
    k8s.db.user(name, namespace, privileges='READ'),
    k8s.secret.externalSecretExtract(
      name=valkeySecretName,
      namespace=namespace,
      key='emqx-users',
      templateData={
        VALKEY_PASSWORD: '{{ .valkey_password }}',
        data: |||
          FLUSHDB
          {{- range $user, $pass := . }}
          {{- if ne $user "valkey_password" }}
          {{- $salt := printf "emqx-salt-%s" $user | sha256sum | trunc 16 }}
          HSET mqtt_user:{{ $user }} password_hash "{{ printf "%s%s" $pass $salt | sha256sum }}" salt "{{ $salt }}" is_superuser 0
          {{- end }}
          {{- end }}
        |||,
      },
    ),
    k8s.secret.externalSecretExtract(
      secretName,
      namespace,
      templateData={
        EMQX_AUTHENTICATION__1__SERVER: cnpgConfig.host.readOnly,
        EMQX_AUTHENTICATION__1__DATABASE: '{{ .DATABASE_NAME }}',
        EMQX_AUTHENTICATION__1__PASSWORD: '{{ .PASSWORD }}',
        EMQX_AUTHENTICATION__1__USERNAME: '{{ .ROLE }}',
        EMQX_AUTHENTICATION__2__MECHANISM: 'jwt',
        EMQX_AUTHENTICATION__2__USE_JWKS: 'true',
        EMQX_AUTHENTICATION__2__ENDPOINT: 'https://cluster.local',
        EMQX_AUTHENTICATION__2__FROM: 'password',
        EMQX_AUTHENTICATION__2__SSL__CACERTFILE: '/var/run/secrets/kubernetes.io/serviceaccount/ca.crt',
        EMQX_AUTHENTICATION__3__MECHANISM: 'password_based',
        EMQX_AUTHENTICATION__3__BACKEND: 'redis',
        EMQX_AUTHENTICATION__3__REDIS_TYPE: 'single',
        EMQX_AUTHENTICATION__3__SERVER: '%s:6379' % valkeyName,
        EMQX_AUTHENTICATION__3__DATABASE: '0',
        EMQX_AUTHENTICATION__3__PASSWORD: '{{ .valkey_password }}',
        EMQX_AUTHENTICATION__3__CMD: 'HMGET mqtt_user:${username} password_hash salt',
        EMQX_AUTHENTICATION__3__PASSWORD_HASH_ALGORITHM__NAME: 'sha256',
        EMQX_AUTHENTICATION__3__PASSWORD_HASH_ALGORITHM__SALT_POSITION: 'suffix',
        EMQX_DASHBOARD__DEFAULT_PASSWORD: '{{ .EMQX_DASHBOARD__DEFAULT_PASSWORD }}',
        EMQX_DASHBOARD__DEFAULT_USERNAME: '{{ .EMQX_DASHBOARD__DEFAULT_USERNAME }}',
      },
      additionalDataFrom=[
        {
          extract: {
            // Needed for argoCD 3.0
            conversionStrategy: 'Default',
            decodingStrategy: 'None',
            metadataPolicy: 'None',
            nullBytePolicy: 'Ignore',
            key: 'emqx-users',
          },
        },
        {
          extract: {
            // Needed for argoCD 3.0
            conversionStrategy: 'Default',
            decodingStrategy: 'None',
            metadataPolicy: 'None',
            nullBytePolicy: 'Ignore',
            key: '%s-%s' % [name, name],
          },
          sourceRef: {
            storeRef: {
              name: '%s-store' % name,
              kind: 'SecretStore',
            },
          },
        },
      ]
    ),
    k8s.argocd.applicationHelm(
      name=name,
      targetnamespace=namespace,
      chart=chart,
      values={
        service: {
          type: 'LoadBalancer',
          loadBalancerIP: input.globals.config.ips.emqx,
          annotations: k8s.helper.annotations.externalDns.hostname('mqtt.%s' % input.globals.config.domain),
        },
        ssl: {
          enabled: true,
          useExisting: false,
          dnsnames: [
            'mqtt.%s' % input.globals.config.domain,
          ],
          issuer: {
            name: input.globals.config.default_issuer,
          },
        },
        extraVolumes: [
          {
            name: configName,
            configMap: {
              name: configName,
            },
          },
        ],
        extraVolumeMounts: [
          {
            name: configName,
            mountPath: '/opt/emqx/etc/acl.conf',
            subPath: 'acl.conf',
          },
        ],
        emqxConfig: {
          EMQX_AUTHENTICATION__1__BACKEND: 'postgresql',
          EMQX_AUTHENTICATION__1__MECHANISM: 'password_based',
          EMQX_AUTHENTICATION__1__PASSWORD_HASH_ALGORITHM__NAME: 'bcrypt',
          EMQX_AUTHENTICATION__1__QUERY: 'SELECT password_hash FROM mqtt_user where username = ${username} LIMIT 1',
          EMQX_LISTENERS__SSL__DEFAULT__SSL_OPTIONS__CERTFILE: '/tmp/ssl/tls.crt',
          EMQX_LISTENERS__SSL__DEFAULT__SSL_OPTIONS__KEYFILE: '/tmp/ssl/tls.key',
        },
        envFromSecret: secretName,
        metrics: {
          enabled: true,
        },
        ingress: {
          dashboard: {
            enabled: true,
            ingressClassName: input.globals.config.ingress.internal.name,
            annotations: {
              'cert-manager.io/cluster-issuer': input.globals.config.default_issuer,
            },
            hosts: [
              domain,
            ],
            tls: [
              {
                hosts: [
                  domain,
                ],
                secretName: 'emqx-dashboard-tls',
              },
            ],
          },
        },
        resources: {
          requests: {
            cpu: '500m',
            memory: '512Mi',
          },
        },
        topologySpreadConstraints: [
          {
            maxSkew: 1,
            topologyKey: 'kubernetes.io/hostname',
            whenUnsatisfiable: 'ScheduleAnyway',
          },
        ],

      },
    ),
    k8s.v1.configmap(configName, namespace, data={
      'acl.conf':
        |||
          {allow, {username, {re, "^dashboard$"}}, subscribe, ["$SYS/#"]}.
          {allow, {username, "kevin"}, all, ["#"]}.

          {allow, {ipaddr, "127.0.0.1"}, all, ["$SYS/#", "#"]}.

          {deny, all, subscribe, ["$SYS/#", {eq, "#"}]}.

          {allow, {username, "esphome"}, all, ["esphome/#", "homeassistant/#"]}.
          {allow, {username, "eq3"}, all, ["eq3_radin/#", "eq3_radout/#", "homeassistant/#"]}.
          {allow, {username, "hass"}, all, ["#"]}.
          {allow, {username, "mqtt-exporter"}, all, ["#"]}.
          {allow, {username, "telegraf"}, all, ["#"]}.
          {allow, {username, "zigbee2mqtt"}, all, ["zigbee2mqtt/#", "homeassistant/#", "solar/#"]}.
          {allow, {username, "hms"}, all, ["hms800wt2/#", "homeassistant/#", "solar/#"]}.
          {allow, {username, "octoprint"}, all, ["zigbee2mqtt/#", "octoPrint/#"]}.
          {allow, {username, "silvia"}, all, ["custom/kitchen/#"]}.

          {allow, {username, "node-red"}, all, ["#"]}.

          {deny, all}.
        |||,
    }),
  ]
