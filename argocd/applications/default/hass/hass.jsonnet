local image = (import 'images.libsonnet').container.hass;
local k8s = import 'k8s.libsonnet';
local globals = import 'globals.libsonnet';

local name = 'hass';
local namespace = 'default';

local service_name = '%s-service' % name;

[
  k8s.db.database(
    name='%s-db' % name,
    namespace=namespace,
    databaseName=name
  ),
  k8s.db.user(
    name=name,
    namespace=namespace,
    database='%s-db' % name,
    secretTemplate={
      'database.yaml': std.manifestYamlDoc({
        db_url: 'postgresql://{{.Role}}:{{.Password}}@{{.Host}}/{{.Database}}?sslmode=disable',
      }, quote_keys=false),
    },
    secretName='%s-db-secret' % name,
  ),
  k8s.v1.service(
    name=service_name,
    namespace=namespace,
    app='%s-deployment' % name,
    ports=[8123],
  ),
  k8s.networking.ingress(
    name='%s-ingress' % name,
    namespace=namespace,
    host='hass.%s' % globals.domain,
    serviceName=service_name,
    servicePort=8123,
    issuer='kokev-issuer',
    ingressClass=globals.ingress.internal.name,
  ),
  k8s.v1.configmap('hass-rules-nickel', namespace, {
    'rules.ncl': importstr 'rules.ncl',
  }),
  k8s.v1.configmap('hass-configuration', namespace, {
    'configuration.yaml': std.manifestYamlDoc({
      logger: {
        default: 'debug',
      },
      default_config: {},
      http: {
        use_x_forwarded_for: true,
        trusted_proxies: ['10.0.0.0/8'],
      },
    }),
  }),
  k8s.apps.statefulSet(
    name='%s-deployment' % name,
    namespace=namespace,
    serviceName=service_name,
    spec={
      securityContext: {
        runAsUser: 1000,
        runAsGroup: 1000,
      },
      initContainers: [
        {
          name: 'render-nickel',
          image: 'nixos/nix',
          securityContext: {
            runAsUser: 0,
          },
          volumeMounts: [
            {
              name: 'hass-rules-nickel',
              mountPath: '/nickel',
            },
            {
              name: 'hass-rules',
              mountPath: '/rules',
            },
          ],
          command: ['/bin/sh', '-c'],
          env: [
            { name: 'HOME', value: '/tmp' },
            { name: 'XDG_CACHE_HOME', value: '/tmp/.cache' },
            { name: 'USER', value: 'root' },
          ],
          args: [
            'id;ls -hal /nickel; nix run --experimental-features "flakes nix-command" nixpkgs#nickel -- export --format yaml /nickel/*.ncl -o /rules/automations.yaml',
          ],
        },
      ],
      containers: [
        {
          name: 'hass',
          image: '%s:%s' % [image.image, image.tag],
          ports: [
            {
              containerPort: 8123,
              protocol: 'TCP',
            },
          ],
          volumeMounts: [
            {
              name: 'hass-config',
              mountPath: '/config',
            },
            {
              name: 'hass-configuration',
              mountPath: '/config/configuration.yaml',
              subPath: 'configuration.yaml',
            },
            {
              name: 'hass-rules',
              mountPath: '/config/rules',
            },
            {
              name: 'db-config',
              mountPath: '/config/database.yaml',
              subPath: 'database.yaml',
            },
          ],
          env: [
            {
              name: 'DISABLE_JEMALLOC',
              value: 'true',
            },
          ],
          livenessProbe: {
            httpGet: {
              path: '/',
              port: 8123,
            },
            initialDelaySeconds: 500,
            periodSeconds: 60,
            timeoutSeconds: 10,
            failureThreshold: 5,
          },
          resources: {
            requests: {
              memory: '512Mi',
            },
          },
        },
      ],
      volumes: [
        {
          name: 'hass-config',
          hostPath: {
            path: '/mnt/shared_data/k8s/hass_new/config',
          },
        },
        {
          name: 'hass-configuration',
          configMap: { name: 'hass-configuration' },
        },
        {
          name: 'hass-rules-nickel',
          configMap: { name: 'hass-rules-nickel' },
        },
        {
          name: 'hass-rules',
          emptyDir: {},
        },
        {
          name: 'db-config',
          secret: {
            secretName: 'hass-db-secret-hass',
          },
        },
      ],
    },
  ),
]
