# SPDX-License-Identifier: Apache-2.0
# Lightweight local OpenASIP (tcecc, tcedisasm, ttasim) Docker image
# Builds cpc/llvmtce (TCE target) + cpc/openasip on Ubuntu 24.04 with Ninja.
FROM ubuntu:24.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    software-properties-common ca-certificates && \
    add-apt-repository -y universe && \
    apt-get update && apt-get install -y --no-install-recommends \
    libwxgtk3.2-dev \
    libboost-all-dev \
    tcl8.6-dev \
    libedit-dev \
    libsqlite3-dev \
    sqlite3 \
    libxerces-c-dev \
    g++ \
    make \
    libffi-dev \
    autoconf \
    automake \
    libtool \
    git \
    cmake \
    ninja-build \
    python3 \
    pkg-config \
    zlib1g-dev \
    bison \
    flex \
    && rm -rf /var/lib/apt/lists/*

# Build OpenASIP-patched LLVM/Clang (tcele target) with bounded link jobs
RUN git clone --single-branch --depth=1 --branch release/18.x https://github.com/cpc/llvmtce.git /tmp/llvmtce && \
    mkdir -p /tmp/llvmtce/build && cd /tmp/llvmtce/build && \
    cmake ../llvm -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX=/usr/local \
      -DLLVM_ENABLE_PROJECTS="clang" \
      -DLLVM_TARGETS_TO_BUILD="X86" \
      -DLLVM_LINK_LLVM_DYLIB=ON \
      -DLLVM_ENABLE_RTTI=ON \
      -DLLVM_ENABLE_ASSERTIONS=OFF \
      -DLLVM_ENABLE_Z3_SOLVER=OFF \
      -DLLVM_INCLUDE_TESTS=OFF \
      -DLLVM_INCLUDE_EXAMPLES=OFF \
      -DLLVM_INCLUDE_BENCHMARKS=OFF \
      -DLLVM_PARALLEL_LINK_JOBS=2 && \
    ninja -j14 && ninja install && \
    rm -rf /tmp/llvmtce

# Build OpenASIP (tcecc, tcedisasm, ttasim)
ENV PATH="/usr/local/bin:${PATH}" \
    LD_LIBRARY_PATH="/usr/local/lib"

RUN printf 'namespace llvm { class MachineBasicBlock { public: void dump() const; }; void MachineBasicBlock::dump() const {} }\n' > /tmp/mbb_stub.cpp && \
    g++ -O2 -fPIC -c /tmp/mbb_stub.cpp -o /tmp/mbb_stub.o && \
    ar rcs /usr/local/lib/libmbb_stub.a /tmp/mbb_stub.o && \
    rm -f /tmp/mbb_stub.cpp /tmp/mbb_stub.o && \
    git clone --depth=1 --branch llvm-17 https://github.com/cpc/openasip.git /tmp/openasip && \
    cd /tmp/openasip/openasip && \
    sed -i 's/ENABLE_RISCV=true/ENABLE_RISCV=false/g' configure.ac && \
    sed -i 's|SUBDIRS += newlib-1.17.0/riscv-llvm||g' Makefile.am && \
    ./autogen.sh && \
    ./configure --prefix=/usr/local --with-llvm=/usr/local LDFLAGS="-Wl,--allow-shlib-undefined" LIBS="-L/usr/local/lib -lmbb_stub" && \
    make -j14 && make install && \
    ldconfig && \
    rm -rf /tmp/openasip

WORKDIR /workspace
