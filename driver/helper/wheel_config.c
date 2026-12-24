/*
 * wheel_config - select USB configuration 1 on the HORI Racing Wheel Overdrive
 * (0F0D:0152 / 0F0D:0151) so macOS publishes its interface and IOKit drivers
 * can match it. Also prints the current configuration.
 *
 * Build: clang tools/wheel_config.c -I/usr/local/include/libusb-1.0 \
 *            -L/usr/local/lib -lusb-1.0 -o tools/wheel_config
 */
#include <stdio.h>
#include <libusb-1.0/libusb.h>

int main(void)
{
    libusb_context *ctx = NULL;
    libusb_device **list = NULL;
    ssize_t n, i;
    int done = 0;

    if (libusb_init(&ctx) != 0) {
        fprintf(stderr, "libusb_init failed\n");
        return 1;
    }
    n = libusb_get_device_list(ctx, &list);
    for (i = 0; i < n; i++) {
        struct libusb_device_descriptor d;
        if (libusb_get_device_descriptor(list[i], &d) != 0) continue;
        if (d.idVendor != 0x0F0D || (d.idProduct != 0x0152 && d.idProduct != 0x0151)) continue;

        libusb_device_handle *h = NULL;
        int r = libusb_open(list[i], &h);
        if (r != 0) {
            fprintf(stderr, "found %04x:%04x bus %d addr %d but open failed: %s\n",
                    d.idVendor, d.idProduct, libusb_get_bus_number(list[i]),
                    libusb_get_device_address(list[i]), libusb_error_name(r));
            continue;
        }
        int cfg = -1;
        libusb_get_configuration(h, &cfg);
        if (cfg == 1) {
            printf("found %04x:%04x: already configured (config=1)\n", d.idVendor, d.idProduct);
            libusb_close(h);
            done = 1;
            continue;
        }
        printf("found %04x:%04x bus %d addr %d, config=%d -> setting config 1\n",
               d.idVendor, d.idProduct, libusb_get_bus_number(list[i]),
               libusb_get_device_address(list[i]), cfg);
        r = libusb_set_configuration(h, 1);
        printf("set_configuration(1) = %s\n", r == 0 ? "ok" : libusb_error_name(r));
        libusb_close(h);
        done = 1;
    }
    libusb_free_device_list(list, 1);
    libusb_exit(ctx);
    if (!done) {
        fprintf(stderr, "wheel not found\n");
        return 2;
    }
    return 0;
}
