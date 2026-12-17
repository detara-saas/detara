FROM mcr.microsoft.com/dotnet/sdk:10.0.405@sha256:8e275ae10c1e25bad09a33afd15ae38a96fb8c7b7183b3a158a35d58e4dd46da AS build
WORKDIR /source
COPY . .
RUN dotnet restore src/Detara.Api/Detara.Api.csproj
RUN dotnet restore tools/Detara.PlatformBootstrap/Detara.PlatformBootstrap.csproj
RUN dotnet publish src/Detara.Api/Detara.Api.csproj -c Release -o /app --no-restore
RUN dotnet publish tools/Detara.PlatformBootstrap/Detara.PlatformBootstrap.csproj -c Release -o /bootstrap --no-restore

FROM mcr.microsoft.com/dotnet/aspnet:10.0.16@sha256:70aed2775011f119f2f2cca25a498b252db7bd67e6a683fd2b76ac729c21e784 AS final
WORKDIR /app
RUN apt-get update \
    && apt-get install --no-install-recommends -y curl \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /var/lib/detara/data-protection-keys \
    && chown -R "$APP_UID:$APP_UID" /var/lib/detara
COPY --from=build /app .
COPY --from=build /bootstrap /tools/platform-bootstrap
USER $APP_UID
EXPOSE 8080
ENTRYPOINT ["dotnet", "Detara.Api.dll"]
