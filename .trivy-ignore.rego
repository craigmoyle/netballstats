package trivy

import rego.v1

# linux-libc-dev is only the kernel's C headers. No kernel code from it runs in a container
# (the host's kernel does), yet it collects hundreds of kernel CVEs that would bury real findings.
default ignore := false

ignore if input.PkgName == "linux-libc-dev"
