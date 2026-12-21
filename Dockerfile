# Multi-stage build for ContosMVC (ContosoUniversity).
#
# The application is an ASP.NET MVC 5 web application targeting .NET Framework
# v4.5.2 and is hosted on IIS. It is a Windows application.
#
# Build stage: Windows Server 2022 LTSC SDK image (matching the .NET Framework)
# produces the Release output. Runtime stage: the base image the job names.

FROM mcr.microsoft.com/dotnet/framework/sdk:4.8-windowsservercore-ltsc2022 AS build

SHELL ["powershell", "-Command"]

WORKDIR /src

# Copy the application source and build the Release output. The project
# restores from NuGet packages.config and then compiles with MSBuild.
COPY . .

RUN nuget restore ContosoUniversity.sln && msbuild ContosoUniversity.sln /p:Configuration=Release /v:m

# Runtime stage: the base image the job names.
#
# NOTE: mcr.microsoft.com/dotnet/aspnet:10.0 is a Linux .NET 10 runtime image
# and does NOT contain the .NET Framework 4.5.2 shared framework or IIS that
# this application requires. The published files are copied into the image as
# the job specifies, but the image cannot execute the application. Before
# deploying, use a Windows Server (IIS) runtime image matching the build
# (e.g. an IIS Windows Server 2022 LTSC image). See docs/DEPLOYMENT.md.

FROM mcr.microsoft.com/dotnet/aspnet:10.0

ENV ASPNETCORE_URLS=http://+:8080
ENV ASPNETCORE_ENVIRONMENT=Production

WORKDIR /app

# Copy the published application files (project's build output) and its web content.
COPY --from=build /src/ContosoUniversity/bin /app/bin
COPY --from=build /src/ContosoUniversity/Content /app/Content
COPY --from=build /src/ContosoUniversity/Scripts /app/Scripts
COPY --from=build /src/ContosoUniversity/fonts /app/fonts
COPY --from=build /src/ContosoUniversity/Views /app/Views
COPY --from=build /src/ContosoUniversity/Global.asax /app/Global.asax
COPY --from=build /src/ContosoUniversity/ApplicationInsights.config /app/ApplicationInsights.config
COPY --from=build /src/ContosoUniversity/Web.config /app/Web.config
COPY --from=build /src/ContosoUniversity/favicon.ico /app/favicon.ico

USER 1654

EXPOSE 8080
