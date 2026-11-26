# Death Race (fabslab/DeathRace, C++/raylib) compiled to WebAssembly and served as static files.
# web.patch: WebGL (GLSL ES 100) copies of the CRT shaders + an Emscripten target in CMake.
FROM emscripten/emsdk:7.0.1 AS build
ARG REF=77f9a2ee0efb33bfaa18211366b2a2284ac77598
WORKDIR /src
RUN git clone https://github.com/fabslab/DeathRace . && git checkout "$REF"
COPY web.patch .
RUN git apply web.patch \
 && emcmake cmake -B build -DPLATFORM=Web -DCMAKE_BUILD_TYPE=Release \
 && cmake --build build -j"$(nproc)" \
 && mkdir /out && cp build/DeathRace.html /out/index.html && cp build/DeathRace.js build/DeathRace.wasm build/DeathRace.data /out/

FROM caddy:2-alpine
COPY --from=build /out /srv
CMD ["caddy", "file-server", "--root", "/srv", "--listen", ":80"]
