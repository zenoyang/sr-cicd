tag=$1
DOCKER_BUILDKIT=1 docker build --build-arg ARTIFACT_SOURCE=local --build-arg LOCAL_REPO_PATH=. -f Dockerfile -t artifactory.devops.xiaohongshu.com/data/starrocks/ci-env-ubuntu:$tag .
docker push artifactory.devops.xiaohongshu.com/data/starrocks/ci-env-ubuntu:$tag