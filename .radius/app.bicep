extension radius

param environment string

// The database type requires credentials. The password is supplied at
// deployment.
@secure()
param postgresDbPassword string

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
    username: 'myadmin'
    password: postgresDbPassword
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
    }
  }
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
      }
    }
  }
  dependsOn: [
    postgresDb
  ]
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
