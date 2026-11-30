// SPDX-License-Identifier: GPL-2.0
/* Debug only (J81 bring-up): read, and optionally write, D2207 registers through the PMIC's own regmap */
#include <linux/i2c.h>
#include <linux/module.h>
#include <linux/regmap.h>

static int bus;
module_param(bus, int, 0444);
static int addr = 0x3c;
module_param(addr, int, 0444);
static int reg = 0x400;
module_param(reg, int, 0444);
static int count = 4;
module_param(count, int, 0444);
static int write = -1;
module_param(write, int, 0444);

static int match(struct device *dev, const void *data)
{
	struct i2c_client *c = i2c_verify_client(dev);

	return c && c->addr == addr && c->adapter->nr == bus;
}

static int __init pmicpeek_init(void)
{
	struct device *dev = bus_find_device(&i2c_bus_type, NULL, NULL, match);
	struct regmap *map;
	unsigned int v;
	int i, ret;

	if (!dev)
		return -ENODEV;
	map = dev_get_regmap(dev, NULL);
	if (!map) {
		put_device(dev);
		return -ENXIO;
	}
	if (write >= 0) {
		ret = regmap_write(map, reg, write);
		pr_info("pmicpeek: write 0x%x = 0x%02x: %d\n", reg, write, ret);
	}
	for (i = 0; i < count; i++) {
		ret = regmap_read(map, reg + i, &v);
		pr_info("pmicpeek: 0x%x = 0x%02x (%d)\n", reg + i, v, ret);
	}
	put_device(dev);
	return -EAGAIN; /* nothing to keep loaded */
}
module_init(pmicpeek_init);
MODULE_LICENSE("GPL");
