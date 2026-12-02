# docker buildx bake: descreve vários builds em um arquivo, como um "compose" para builds.
# Rode da RAIZ do repositório (os caminhos abaixo são relativos a ela):
#   docker buildx bake -f exemplos/11-buildkit/docker-bake.hcl            # grupo default: test e prod
#   docker buildx bake -f exemplos/11-buildkit/docker-bake.hcl dev        # só o alvo dev
#   VERSION=1.2.0 docker buildx bake -f exemplos/11-buildkit/docker-bake.hcl prod
#   docker buildx bake -f exemplos/11-buildkit/docker-bake.hcl --print    # configuração resolvida

variable "VERSION" {
  default = "dev"
}

variable "IMAGE" {
  default = "learn-docker"
}

group "default" {
  targets = ["test", "prod"]
}

# Alvo "abstrato": os outros herdam dele.
target "_base" {
  context    = "app"
  dockerfile = "../exemplos/11-buildkit/Dockerfile"   # relativo ao context
  contexts = {
    tests = "exemplos/11-buildkit/tests"
  }
}

target "dev" {
  inherits = ["_base"]
  target   = "dev"
  tags     = ["${IMAGE}:dev"]
}

target "test" {
  inherits = ["_base"]
  target   = "test"
  output   = ["type=cacheonly"]
}

target "prod" {
  inherits = ["_base"]
  target   = "prod"
  args = {
    APP_VERSION = VERSION
  }
  tags = ["${IMAGE}:${VERSION}", "${IMAGE}:latest"]
}
