# Multi-stage build for the ContosoUniversity ASP.NET Core application.
# Build stage: the .NET 10 SDK image builds and publishes the project.
FROM mcr.microsoft.com/dotnet/sdk:10.0 AS build
WORKDIR /src

# Restore first (project file copied alone) so dependency layers are cached.
COPY ContosoUniversity/ContosoUniversity.csproj ContosoUniversity/
RUN dotnet restore ContosoUniversity/ContosoUniversity.csproj

# Copy the source and publish the framework-dependent deployment.
COPY . .
RUN dotnet publish ContosoUniversity/ContosoUniversity.csproj -c Release -o /app/publish

# Runtime stage: ASP.NET Core 10 runtime (non-root user, port 8080).
FROM mcr.microsoft.com/dotnet/aspnet:10.0
WORKDIR /app

COPY --from=build /app/publish .

# Production mode, and the container entrypoint listens on 8080.
ENV ASPNETCORE_ENVIRONMENT=Production
ENV ASPNETCORE_URLS=http://+:8080
ENV DOTNET_RUNNING_IN_CONTAINER=true
# Cap the .NET garbage collector at 75% of the container memory limit.
ENV DOTNET_GCHeapHardLimitPercent=75
# Culture and timezone defaults (UTC).
ENV LANG=C.UTF-8
ENV TZ=UTC

EXPOSE 8080

# The base image ships a non-root user; run as it (do not change).
USER $APP_UID

# Graceful shutdown: Kestrel stops accepting requests on SIGTERM and drains.
ENTRYPOINT ["dotnet", "ContosoUniversity.dll"]
