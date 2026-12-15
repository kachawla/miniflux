extension radius

param environment string

// The database type requires credentials. The password is supplied at
// deployment.
@secure()
param postgresDbPassword string

// Password of the admin user that Miniflux creates at first start.
@secure()
param adminPassword string

@secure()
param registryUsername string

@secure()
param registryPassword string

var postgresDbUsername = 'myadmin'

resource minifluxApp 'Radius.Core/applications@2025-08-01-preview' = {
  name: 'miniflux'
  properties: {
    environment: environment
  }
}

// Miniflux stores all of its data in PostgreSQL (DATABASE_URL).
resource postgresDb 'Radius.Data/postgreSqlDatabases@2025-08-01-preview' = {
  name: 'db'
  properties: {
    environment: environment
    application: minifluxApp.id
    codeReference: 'internal/database/postgresql.go#L15'
    database: 'miniflux'
    username: postgresDbUsername
    password: postgresDbPassword
  }
}

resource appSecrets 'Radius.Security/secrets@2025-08-01-preview' = {
  name: 'app-secrets'
  properties: {
    environment: environment
    application: minifluxApp.id
    codeReference: 'internal/config/options.go#L70'
    data: {
      postgresDbPassword: {
        value: postgresDbPassword
      }
      adminPassword: {
        value: adminPassword
      }
    }
  }
}

// Do not change this name. The deploy workflow configures the containerImages Recipe to read it.
resource registryCreds 'Radius.Security/secrets@2025-08-01-preview' = {
  name: 'radius-ghcr-registry-creds'
  properties: {
    environment: environment
    application: minifluxApp.id
    // The graph hides this secret, so its reference needs no line.
    codeReference: '.radius/app.bicep'
    data: {
      username: {
        value: registryUsername
      }
      password: {
        value: registryPassword
      }
    }
  }
}

// The published image is built from packaging/docker/alpine/Dockerfile with
// the repository root as the build context.
resource minifluxImage 'Radius.Compute/containerImages@2025-08-01-preview' = {
  name: 'miniflux-image'
  properties: {
    environment: environment
    application: minifluxApp.id
    codeReference: 'packaging/docker/alpine/Dockerfile#L1'
    build: {
      source: 'git::https://github.com/kachawla/miniflux.git?ref=598e181ef11463b77b97d1831aede779fd42376b'
      dockerfile: 'packaging/docker/alpine/Dockerfile'
      // The build stage is a plain FROM with RUN steps, so it builds only for
      // the build machine's platform.
      platforms: [
        'linux/amd64'
      ]
      // The Makefile reads the version with git describe.
      args: {
        BUILDKIT_CONTEXT_KEEP_GIT_DIR: '1'
      }
    }
  }
  dependsOn: [
    registryCreds
  ]
}

resource minifluxContainer 'Radius.Compute/containers@2025-08-01-preview' = {
  name: 'miniflux'
  properties: {
    environment: environment
    application: minifluxApp.id
    codeReference: 'main.go#L10'
    containers: {
      miniflux: {
        image: minifluxImage.properties.imageReference
        ports: {
          http: {
            containerPort: 8080
          }
        }
        env: {
          // lib/pq key/value DSN; the password comes from PGPASSWORD.
          DATABASE_URL: {
            value: 'host=${postgresDb.properties.host} port=${string(postgresDb.properties.port)} dbname=${postgresDb.properties.database} user=${postgresDbUsername} sslmode=verify-full sslrootcert=/etc/ssl/rds/postgres/ca.pem'
          }
          PGPASSWORD: {
            valueFrom: {
              secretKeyRef: {
                secretName: appSecrets.name
                key: 'postgresDbPassword'
              }
            }
          }
          RUN_MIGRATIONS: {
            value: '1'
          }
          CREATE_ADMIN: {
            value: '1'
          }
          ADMIN_USERNAME: {
            value: 'admin'
          }
          ADMIN_PASSWORD: {
            valueFrom: {
              secretKeyRef: {
                secretName: appSecrets.name
                key: 'adminPassword'
              }
            }
          }
        }
        volumeMounts: [
          {
            volumeName: 'postgresDbCa'
            mountPath: '/etc/ssl/rds/postgres'
          }
        ]
      }
    }
    volumes: {
      postgresDbCa: {
        secretName: '${length(postgresDb.name) <= 43 && postgresDb.name == toLower(postgresDb.name) ? postgresDb.name : '${toLower(take(postgresDb.name, 29))}-${uniqueString(postgresDb.name)}'}-postgresql-rds-ca'
      }
    }
  }
}

// BASE_URL is the public URL that a production deployment must set.
resource minifluxRoute 'Radius.Compute/routes@2025-08-01-preview' = {
  name: 'miniflux-route'
  properties: {
    environment: environment
    application: minifluxApp.id
    codeReference: 'internal/config/options.go#L103'
    kind: 'HTTP'
    rules: [
      {
        matches: [
          {
            httpPath: '/'
          }
        ]
        destinationContainer: {
          resourceId: minifluxContainer.id
          containerName: 'miniflux'
          containerPort: 8080
        }
      }
    ]
  }
}
