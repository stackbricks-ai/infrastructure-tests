# A release of a small device: list, scan, start and signature

`build.sh` makes the software of a small networked device with [Buildroot](https://buildroot.org): Linux, SSH, a web client, MQTT and TLS on an emulated ARM board. It builds an older version (2025.02) and a later one from the same series (2025.02.21, with kernel 6.12.119 instead of 6.12.19), and writes the list of components with Buildroot's own `generate-cyclonedx`. `check.sh` scans both lists, starts both images and signs the result.

| Check | 2025.02 | 2025.02.21 |
|---|---|---|
| Versions in the list compared with the running device | 5 of 5 the same | 5 of 5 the same |
| Known weaknesses in programs and libraries | 72, none marked as solved | 4, three of them already patched by Buildroot |
| Known weaknesses in the Linux kernel, by version number | 10,345 | 1,636 |
| of these, in source files that this kernel does not contain | 9,068 | 1,284 |
| Left for a person to look at, programs and kernel | 1,349 | 353 |

| Signature check | Result |
|---|---|
| Genuine image | Accepted |
| Image changed by one byte | Noticed |
| Image and its checksum list both changed | Noticed |

Three things we learned:

- **Updating did most of the work.** The later version of the same series left about a quarter of the items to look at.
- **A scan by version number alone is not usable for a kernel.** Almost nine of ten findings in the older image concern parts such as Wi-Fi, Bluetooth or server network cards that are not in this device.
- **The list missed one part.** The C library (glibc 2.39) came with a ready-made compiler package, so the list names the package and not the library. By version number it has 46 known weaknesses, 19 of them high or critical, in both images. Check this in your own builds.

What this does not show:

- "Left to look at" does not mean that the device can be attacked. A person has to judge each item.
- The table leaves out 14 findings for each version. They are in tools that only build the image, such as flex and bison, and are not on the device.
- The kernel sorting uses the file names in the [kernel team's own records](https://git.kernel.org/pub/scm/linux/security/vulns.git). 68 findings have no file name there, so they stay on the list. `results/sample-*.tsv` holds 35 random cases for each version. We read those of the later version by hand.
- The scan for the C library uses the version number. We did not check which patches the compiler package already contains.
- The signature is not entered in a public log, so it does not prove when it was made. The customer needs our public key from a separate source.
- The board is emulated. A real device also has a boot loader, drivers and an update system, which are not covered here.
- Builds took 16 and 18 minutes of machine time. That says nothing about hours of work.
- This is a technical test, not a statement that a product complies with the Cyber Resilience Act.

To run it:

```bash
./build.sh 2025.02
./build.sh 2025.02.21
./check.sh 2025.02 2025.02.21
```

The build needs Debian 12 with [Buildroot's usual packages](https://buildroot.org/downloads/manual/manual.html#requirement), and as root also `FORCE_UNSAFE_CONFIGURE=1`. The checks need QEMU, Syft, Grype and Cosign. We built each version on its own machine. `sample.py` made the random cases. We removed the email addresses of the patch authors from the two component lists in `results`. Nothing else in them was changed. The signing key is made at the start and disappears with the machine. The numbers are in `results`, from 28 December 2026. Your own numbers will differ with the date.
