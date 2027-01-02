local k8s = import 'k8s.libsonnet';
{
  secretStoreKubernetes(name, namespace, targetNamespace=namespace):: [
    {
      apiVersion: 'rbac.authorization.k8s.io/v1',
      kind: 'Role',
      metadata: {
        name: name,
        namespace: namespace,
      },
      rules: [
        {
          apiGroups: [
            '',
          ],
          resources: [
            'secrets',
          ],
          verbs: [
            'list',
            'get',
            'watch',
          ],
        },
        {
          apiGroups: [
            'authorization.k8s.io',
          ],
          resources: [
            'selfsubjectrulesreviews',
          ],
          verbs: [
            'create',
          ],
        },
      ],
    },
    {
      apiVersion: 'v1',
      kind: 'ServiceAccount',
      metadata: {
        name: name,
        namespace: namespace,
      },
    },
    {
      apiVersion: 'rbac.authorization.k8s.io/v1',
      kind: 'RoleBinding',
      metadata: {
        name: name,
        namespace: namespace,
      },
      subjects: [
        {
          kind: 'ServiceAccount',
          name: name,
          namespace: namespace,
        },
      ],
      roleRef: {
        kind: 'Role',
        name: name,
        apiGroup: 'rbac.authorization.k8s.io',
      },
    },
    {
      apiVersion: 'external-secrets.io/v1',
      kind: 'SecretStore',
      metadata: {
        name: name,
        namespace: namespace,
      },
      spec: {
        provider: {
          kubernetes: {
            remoteNamespace: targetNamespace,
            server: {
              caProvider: {
                type: 'ConfigMap',
                name: 'kube-root-ca.crt',
                key: 'ca.crt',
              },
            },
            auth: {
              serviceAccount: {
                name: name,
                namespace: namespace,
              },
            },
          },
        },
      },
    },
  ],
  externalSecretExtract(name, namespace, key=name, labels={}, additionalDataFrom=[], templateData={}, secretStoreRef={ kind: 'ClusterSecretStore', name: 'vault-secrets' }, manifest=null, templateFrom=[], annotations={}, data={}):: {
    apiVersion: 'external-secrets.io/v1',
    kind: 'ExternalSecret',
    metadata: {
      name: name,
      namespace: namespace,
      [if labels != {} then 'labels']: labels,
    },
    spec: {
      refreshInterval: '1h',
      secretStoreRef: secretStoreRef,
      target: {
        template: {
          engineVersion: 'v2',
          data: templateData,
          [if templateFrom != [] then 'templateFrom']: templateFrom,
          [if annotations != {} then 'metadata']: {
            annotations: annotations,
          },
        } + if labels != {} then { metadata+: { labels: labels } } else {},
        name: name,
        creationPolicy: 'Owner',
        [if manifest != null then 'manifest']: manifest,
      },
      dataFrom: [{
        extract: {
          // Needed for argoCD 3.0
          conversionStrategy: 'Default',
          decodingStrategy: 'None',
          metadataPolicy: 'None',
          nullBytePolicy: 'Ignore',
          key: key,
        },
      }] + additionalDataFrom,
      [if std.length(data) > 0 then 'data']: data,
    },
  },
  // TODO: support multiple sources
  externalSecretTemplate(name, namespace, key, labels={}, data={}, manifest=null):: {
    apiVersion: 'external-secrets.io/v1',
    kind: 'ExternalSecret',
    metadata: {
      name: name,
      namespace: namespace,
      [if labels != {} then 'labels']: labels,
    },
    spec: {
      refreshInterval: '1h',
      secretStoreRef: {
        kind: 'ClusterSecretStore',
        name: 'vault-secrets',
      },
      target: {
        template: {
          engineVersion: 'v2',
          data: data,
        },
        name: name,
        creationPolicy: 'Owner',
        [if manifest != null then 'manifest']: manifest,
      },
      dataFrom: [{
        extract: {
          // Needed for argoCD 3.0
          conversionStrategy: 'Default',
          decodingStrategy: 'None',
          metadataPolicy: 'None',
          key: key,
        },
      }],
    },
  },
  passwordGenerator(name, namespace, length=64, repeat=true, additionalSpec={}):: k8s.builder.definition.new('generators.external-secrets.io/v1alpha1', 'Password', name, namespace).withSpec({
    length: length,
    allowRepeat: repeat,
  } + additionalSpec),

  password(name, namespace, generatorName=name)::
    k8s.builder.definition.new('external-secrets.io/v1', 'ExternalSecret', name, namespace).withSpec({
      refreshInterval: '0',
      target: {
        name: name,
        creationPolicy: 'Owner',
      },
      dataFrom: [
        {
          sourceRef: {
            generatorRef: {
              apiVersion: 'generators.external-secrets.io/v1alpha1',
              kind: 'Password',
              name: generatorName,
            },
          },
        },
      ],
    }),
  passwordSecret(name, namespace, length, additionalPasswordSpec={}):: [
    self.passwordGenerator(name, namespace, length, additionalSpec=additionalPasswordSpec),
    self.password(name, namespace),
  ],
}
