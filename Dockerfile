FROM rocker/r-ver:4.5.2@sha256:fd4ccdd3a4a6f7ef805e2daeee2a0fe3bf126bc231f36351223baecf5a595a4c AS build

RUN apt-get update && apt-get install -y --no-install-recommends \
    git \
    libcurl4-openssl-dev \
    libpq-dev \
    libssl-dev \
    libsodium-dev \
    libxml2-dev \
    pkg-config \
    zlib1g-dev \
    make \
    g++ \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Copy all source code  
COPY . /app

# Runtime stage — install packages and app
FROM rocker/r-ver:4.5.2@sha256:fd4ccdd3a4a6f7ef805e2daeee2a0fe3bf126bc231f36351223baecf5a595a4c

# upgrade: the pinned base can lag Ubuntu's security fixes.
RUN apt-get update && apt-get upgrade -y && apt-get install -y --no-install-recommends \
    libcurl4-openssl-dev \
    libpq-dev \
    libssl-dev \
    libsodium-dev \
    libxml2-dev \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Install runtime R packages from a dated Posit Package Manager snapshot that matches
# the renv.lock versions, so rebuilds get the locked versions, not "latest".
# superNetballR is GitHub-sourced in renv.lock, so install it explicitly and fail
# the build if any required package is still missing.
RUN R --no-restore --no-save -q -e 'options(repos=c(PPM="https://packagemanager.posit.co/cran/__linux__/noble/2026-03-12"));cran_packages=c("askpass","bit","bit64","blob","cli","cpp11","crayon","curl","DBI","dplyr","fastmap","generics","glue","hms","httpuv","httr","jsonlite","later","lifecycle","lubridate","magrittr","mime","openssl","otel","pillar","pkgconfig","plumber","promises","purrr","R6","Rcpp","remotes","renv","rlang","RPostgres","RSQLite","sodium","stringi","stringr","swagger","sys","tibble","tidyr","tidyselect","timechange","utf8","vctrs","webutils","withr");install.packages(cran_packages,Ncpus=parallel::detectCores());remotes::install_url("https://github.com/craigmoyle/superNetballR_updated/archive/refs/tags/v0.3.1.tar.gz",dependencies=TRUE,upgrade="never");remotes::install_url("https://github.com/craigmoyle/netballR/archive/refs/tags/v0.5.0.tar.gz",dependencies=TRUE,upgrade="never");required_packages=c(setdiff(cran_packages,"remotes"),"superNetballR","netballR");missing=required_packages[!vapply(required_packages,requireNamespace,logical(1),quietly=TRUE)];if(length(missing)) stop(sprintf("Missing required packages: %s",paste(missing,collapse=", ")));cat("Package installation complete\n")'

ARG BUILD_TIMESTAMP=unknown
LABEL build.timestamp="${BUILD_TIMESTAMP}" \
      org.statsball.international-scope="senior-womens-national-v1"

# Copy only application code
COPY --from=build /app /app

ENV NETBALL_STATS_REPO_ROOT=/app
ENV NETBALL_STATS_HOST=0.0.0.0
ENV NETBALL_STATS_PORT=8000
ENV R_PROFILE_USER=""
ENV RENV_PROFILE_ALLOWED=false

# /app stays root-owned: the runtime user only reads code. Jobs write to mounted
# volumes (/cache, /reports), never to /app.
RUN useradd -u 1000 -m -s /bin/false netballstats

EXPOSE 8000

USER netballstats

# Run plumber (one or more workers) without loading project .Rprofile (which triggers renv)
CMD ["bash", "scripts/run_api_workers.sh"]
