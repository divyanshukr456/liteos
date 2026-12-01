#!/bin/sh
# LiteOS ISO version tracking and metadata generation
VERSION="1.0"
BUILD_DATE=$(date +%Y%m%d)
BUILD_TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)
KERNEL_VERSION=$(uname -r)

# Output version info
cat > /tmp/liteos-version <<EOF
# LiteOS Version Information
VERSION="$VERSION"
BUILD_DATE="$BUILD_DATE"
BUILD_TIMESTAMP="$BUILD_TIMESTAMP"
KERNEL_VERSION="$KERNEL_VERSION"
DIST="noble"
DIST_CODENAME="24.04 LTS"
EOF

cat /tmp/liteos-version
