/* SPDX-License-Identifier: GPL-2.0 */
#ifndef _XIAOMI_HWID_H_
#define _XIAOMI_HWID_H_

#include <linux/types.h>

enum CountryType {
	CountryCN = 0x00,
	CountryGlobal = 0x01,
	CountryIndia = 0x02,
	CountryJapan = 0x03,
};

extern uint32_t get_hw_country_version(void);
extern uint32_t get_hw_version_platform(void);

#endif /* _XIAOMI_HWID_H_ */
