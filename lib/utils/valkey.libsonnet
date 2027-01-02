local builder = import 'builder/builder.libsonnet';
local valkeyImage = (import 'images.libsonnet').container.valkey;
{
  new(name, namespace, port=6379):: [
    builder.apps.deployment.new(name, namespace).withContainer(
      builder.apps.container
      .new(name, valkeyImage.image, valkeyImage.tag)
      .withPort(port)
    ),
    builder.core.service.new(name, namespace).withPort(port),
  ],

  newWithData(name, namespace, secretName, port=6379)::
    local valkeyCliCmd = 'valkey-cli -a "$VALKEY_PASSWORD" -p %d' % port;
    [
      builder.apps.deployment.new(name, namespace).withContainer(
        builder.apps.container
        .new(name, valkeyImage.image, valkeyImage.tag)
        .withPort(port)
        .withArgs([
          '--requirepass',
          '$(VALKEY_PASSWORD)',
          '--save',
          '',
          '--appendonly',
          'no',
          '--port',
          std.toString(port),
        ])
        .withEnvValueFromSecret('VALKEY_PASSWORD', secretName, 'VALKEY_PASSWORD')
        .withMount('data', '/static_data', subPath='data', readonly=true)
        .withExtraSpec({
          lifecycle: {
            postStart: {
              exec: {
                command: [
                  '/bin/sh',
                  '-c',
                  'until %(valkeyCliCmd)s ping; do sleep 1; done; %(valkeyCliCmd)s --pipe < /static_data' % { valkeyCliCmd: valkeyCliCmd },
                ],
              },
            },
          },
          readinessProbe: {
            exec: {
              command: [
                '/bin/sh',
                '-c',
                'test "$(%s dbsize)" -gt 0' % valkeyCliCmd,
              ],
            },
            initialDelaySeconds: 1,
            periodSeconds: 2,
          },
        })
      )
      .withReloaderAnnotation()
      .withVolume({
        name: 'data',
        secret: {
          secretName: secretName,
        },
      })
      ,
      builder.core.service.new(name, namespace).withPort(port),
    ],


}
