Liberation Sans 1.07.4 - corresponding source

The four unmodified LiberationSans-*.ttf files from pdfjs-dist 6.5.438
match Debian fonts-liberation 1:1.07.4-11 byte for byte. Copyright (C)
2007 Red Hat, Inc. All rights reserved. See ../LICENSE_LIBERATION for
GPL version 2 and the font exceptions. See debian/copyright after unpacking
for the Debian notices. These terms apply to the fonts.

This directory contains the original editable FontForge SFD sources and
build scripts (orig.tar.gz), Debian patches and build rules (debian.tar.xz),
and the source package description (.dsc). Their origin is
https://deb.debian.org/debian/pool/main/f/fonts-liberation/

Rebuild on Debian or Ubuntu with dpkg-dev, make, patch and fontforge-nox.
Run from this source directory:
  (cd .. && sha256sum -c source/SHA256SUMS)
  dpkg-source -x fonts-liberation_1.07.4-11.dsc
  cd fonts-liberation-1.07.4
  make

dpkg-source applies debian/patches/series. Use debian-keyring to verify
the maintainer signature. The inputs are src/LiberationSans-*.sfd and
the output is liberation-fonts-ttf-1.07.4/LiberationSans-*.ttf. For the
Debian package build, install the dependencies in debian/control and use
dpkg-buildpackage -us -uc -b in a freshly unpacked tree instead of make.
FontForge versions and timestamps can affect the generated binaries.
The supplied checksums refer to the distributed files.

Keep this directory and ../LICENSE_LIBERATION available alongside the
fonts when redistributing the web bundle, including on static hosts.
