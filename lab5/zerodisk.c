// SPDX-License-Identifier: GPL-2.0
#include <linux/module.h>
#include <linux/init.h>
#include <linux/version.h>
#include <linux/blkdev.h>
#include <linux/bio.h>
#include <linux/err.h>

#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 15, 0)
#error "Нужно ядро Linux 5.15 или новее"
#endif

#define ZD_NAME "zerodisk"
#define ZD_SECTOR_SIZE 512

static int zd_major;                
static struct gendisk *zd_disk; 

static unsigned long size_mb = 1024;
module_param(size_mb, ulong, 0444);
MODULE_PARM_DESC(size_mb, "Размер устройства в МБ (по умолчанию 1024)");


#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 16, 0)
static blk_qc_t zd_submit_bio(struct bio *bio)
#else
static void zd_submit_bio(struct bio *bio)
#endif
{
	if (bio_op(bio) == REQ_OP_READ)
		zero_fill_bio(bio);
	else
		bio->bi_status = BLK_STS_NOTSUPP;

	bio_endio(bio);      
#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 16, 0)
	return BLK_QC_T_NONE;
#endif
}

static const struct block_device_operations zd_fops = {
	.owner      = THIS_MODULE,
	.submit_bio = zd_submit_bio,
};

static void zd_free_disk(void)
{
	del_gendisk(zd_disk);    
#if LINUX_VERSION_CODE < KERNEL_VERSION(6, 0, 0)
	blk_cleanup_disk(zd_disk);
#else
	put_disk(zd_disk);
#endif
}

static int __init zd_init(void)
{
	int ret;
	sector_t sectors = ((sector_t)size_mb << 20) >> SECTOR_SHIFT;
#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 9, 0)
	struct queue_limits lim = {
		.logical_block_size  = ZD_SECTOR_SIZE,
		.physical_block_size = ZD_SECTOR_SIZE,
	};
#endif


	zd_major = register_blkdev(0, ZD_NAME);
	if (zd_major < 0)
		return zd_major;

#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 9, 0)
	zd_disk = blk_alloc_disk(&lim, NUMA_NO_NODE);
	if (IS_ERR(zd_disk)) {
		ret = PTR_ERR(zd_disk);
		goto err_unregister;
	}
#else
	zd_disk = blk_alloc_disk(NUMA_NO_NODE);
	if (!zd_disk) {
		ret = -ENOMEM;
		goto err_unregister;
	}
#endif

	zd_disk->major       = zd_major;
	zd_disk->first_minor = 0;
	zd_disk->minors      = 1;
	zd_disk->fops        = &zd_fops;
	snprintf(zd_disk->disk_name, DISK_NAME_LEN, "%s", ZD_NAME);
	set_capacity(zd_disk, sectors);  
	set_disk_ro(zd_disk, true);    

	ret = add_disk(zd_disk);
	if (ret)
		goto err_put_disk;

	pr_info(ZD_NAME ": загружен, major=%d, размер=%lu МБ\n",
		zd_major, size_mb);
	return 0;

err_put_disk:
#if LINUX_VERSION_CODE < KERNEL_VERSION(6, 0, 0)
	blk_cleanup_disk(zd_disk);
#else
	put_disk(zd_disk);
#endif
err_unregister:
	unregister_blkdev(zd_major, ZD_NAME);
	return ret;
}

static void __exit zd_exit(void)
{
	zd_free_disk();
	unregister_blkdev(zd_major, ZD_NAME);
	pr_info(ZD_NAME ": выгружен\n");
}

module_init(zd_init);
module_exit(zd_exit);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Блочное устройство, имитирующее /dev/zero (только чтение)");
