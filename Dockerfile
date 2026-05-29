# 以当前线上3.5.14的编译镜像为基础
FROM starrocks/dev-env-ubuntu:3.5.14 

# 安装 jq（解析 JSON 必须用它）
RUN apt-get update && apt-get install -y jq && rm -rf /var/lib/apt/lists/*

# 替换 Maven 配置文件
#RUN mv /usr/share/maven/conf/settings.xml /usr/share/maven/conf/settings_bak.xml
#COPY settings.xml /tmp/settings.xml
#RUN cp /tmp/settings.xml /usr/share/maven/conf/ && \
#    chmod 644 /usr/share/maven/conf/settings.xml

# 拷贝 ci_tools 目录下的所有脚本到 /lib/ci-tool/
# 注意：需要在构建时 ci_tools 目录和 Dockerfile 在同一路径下
#COPY ci_tools/ /lib/ci-tool/

# 确保脚本可执行
#RUN chmod +x /lib/ci-tool/*

# 提前定义变量（如果基础镜像已经有TP_INSTALL_DIR可以删掉这行）
ENV TP_INSTALL_DIR=/var/local/thirdparty/installed

# ------------------ 新增clucene更新逻辑开始 ------------------
# 1. 清理旧版本clucene文件（头文件、静态库、cmake/pkgconfig 描述）
RUN rm -rf ${TP_INSTALL_DIR}/include/CLucene \
    && rm -f ${TP_INSTALL_DIR}/include/CLucene.h \
    && rm -f ${TP_INSTALL_DIR}/lib/libclucene-core-static.a \
    && rm -f ${TP_INSTALL_DIR}/lib/libclucene-shared-static.a \
    && rm -f ${TP_INSTALL_DIR}/lib/libclucene-contribs-lib.a \
    && rm -rf ${TP_INSTALL_DIR}/lib/CLuceneConfig.cmake \
    && rm -f ${TP_INSTALL_DIR}/lib/pkgconfig/libclucene-core.pc

# 2. ADD指令会自动把本地tar.gz压缩包解压到镜像内的/tmp目录下
# 解压后自动生成 clucene-starrocks-2026.04.09 目录，内含 include、lib
ADD clucene-starrocks-2026.04.09-x86_64.tar.gz /tmp/

# 3. 把解压后的产物拷贝到目标路径、对齐权限、清理临时文件
RUN cp -r /tmp/clucene-starrocks-2026.04.09/include/CLucene ${TP_INSTALL_DIR}/include/ \
    && cp /tmp/clucene-starrocks-2026.04.09/include/CLucene.h ${TP_INSTALL_DIR}/include/ \
    && cp /tmp/clucene-starrocks-2026.04.09/lib/libclucene-core-static.a ${TP_INSTALL_DIR}/lib/ \
    && cp /tmp/clucene-starrocks-2026.04.09/lib/libclucene-shared-static.a ${TP_INSTALL_DIR}/lib/ \
    && cp /tmp/clucene-starrocks-2026.04.09/lib/libclucene-contribs-lib.a ${TP_INSTALL_DIR}/lib/ \
    && cp -r /tmp/clucene-starrocks-2026.04.09/lib/CLuceneConfig.cmake ${TP_INSTALL_DIR}/lib/ \
    && mkdir -p ${TP_INSTALL_DIR}/lib/pkgconfig \
    && cp /tmp/clucene-starrocks-2026.04.09/lib/pkgconfig/libclucene-core.pc ${TP_INSTALL_DIR}/lib/pkgconfig/ \
    && chmod -R 755 ${TP_INSTALL_DIR}/include/CLucene \
    && chmod 644 ${TP_INSTALL_DIR}/include/CLucene.h \
    && chmod 644 ${TP_INSTALL_DIR}/lib/libclucene-core-static.a \
    && chmod 644 ${TP_INSTALL_DIR}/lib/libclucene-shared-static.a \
    && chmod 644 ${TP_INSTALL_DIR}/lib/libclucene-contribs-lib.a \
    && rm -rf /tmp/clucene-starrocks-2026.04.09 # 清理临时文件，减少镜像体积
# ------------------ 新增clucene更新逻辑结束 ------------------

# ------------------ 新增tantivy编译依赖（Rust 工具链 + cargo registry 缓存）开始 ------------------
# 1. Rust 工具链：rustup + 1.88.0 + crates.io 走 rsproxy 镜像
#    安装脚本 install-rust.sh 拷自 starrocks 仓库 docker/dev-env/install-rust.sh，与该仓库保持同步。
COPY install-rust.sh /tmp/install-rust.sh
RUN chmod +x /tmp/install-rust.sh \
 && bash /tmp/install-rust.sh \
 && rm /tmp/install-rust.sh

ENV RUSTUP_HOME=/root/.rustup \
    CARGO_HOME=/root/.cargo \
    RUSTUP_DIST_SERVER=https://rsproxy.cn \
    RUSTUP_UPDATE_ROOT=https://rsproxy.cn/rustup \
    PATH=/root/.cargo/bin:$PATH

# 2. cargo-fetch-context: 最小 cargo fetch 上下文，包含：
#      - tantivy-binding/Cargo.toml + Cargo.lock + 占位 src/lib.rs + 占位 build.rs
#      - contrib/tantivy/Cargo.toml + 各 workspace 成员的 Cargo.toml + 占位 src/lib.rs
#    不含任何真实 tantivy 源代码。
#    cargo-fetch-context 由开发者手工维护（当 tantivy 升级或 binding 的 Cargo.toml/Cargo.lock 变动时需要重新生成）
COPY cargo-fetch-context /tmp/sr

# 3. cargo fetch 走 rsproxy 镜像下载所有 tantivy 依赖到 ~/.cargo/registry，
#    然后整体迁移到 ${TP_INSTALL_DIR}/cargo-registry/ 并 symlink 回去。
#    BE 编译时 cargo 走 ~/.cargo/registry → /var/local/thirdparty/installed/cargo-registry，
#    所有依赖直接从该目录读取，无需联网下载。
RUN cd /tmp/sr/be/src/storage/index/inverted/tantivy/tantivy-binding \
 && cargo fetch \
 && mkdir -p ${TP_INSTALL_DIR}/cargo-registry \
 && mv /root/.cargo/registry/* ${TP_INSTALL_DIR}/cargo-registry/ \
 && rmdir /root/.cargo/registry \
 && ln -s ${TP_INSTALL_DIR}/cargo-registry /root/.cargo/registry \
 && rm -rf /tmp/sr \
 && echo "===== cargo dep cache size =====" \
 && du -sh ${TP_INSTALL_DIR}/cargo-registry

# 4. 校验：cargo / rustc 可用，1.88.0 toolchain 已就位，registry symlink 有效
RUN cargo --version \
 && rustc +1.88.0 --version \
 && ls -ld /root/.cargo/registry \
 && ls ${TP_INSTALL_DIR}/cargo-registry | head
# ------------------ 新增tantivy编译依赖结束 ------------------

CMD ["/bin/bash"]
