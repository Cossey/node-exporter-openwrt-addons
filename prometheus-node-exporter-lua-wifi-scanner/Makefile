# OpenWrt package Makefile for prometheus-node-exporter-lua-wifi-scanner

NAME:=prometheus-node-exporter-lua-wifi-scanner
PKG_NAME:=$(NAME)
PKG_VERSION:=1
PKG_RELEASE:=1
PKG_LICENSE:=BSD-3-Clause
PKG_MAINTAINER:=maintainer <stewart.cossey@gmail.com>

include $(TOPDIR)/rules.mk
include $(INCLUDE_DIR)/package.mk

define Package/$(PKG_NAME)
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=Prometheus node exporter Lua WiFi scanner
  DEPENDS:=+prometheus-node-exporter-lua
endef

define Package/$(PKG_NAME)/description
  Export WiFi scan metrics (visible APs) for Prometheus using node exporter Lua collectors.
endef

define Build/Compile
  true
endef

define Package/$(PKG_NAME)/install
  $(INSTALL_DIR) $(1)/usr/lib/lua/prometheus-collectors
  $(INSTALL_DATA) files/usr/lib/lua/prometheus-collectors/wifi_scanner.lua $(1)/usr/lib/lua/prometheus-collectors/wifi_scanner.lua
  $(INSTALL_DIR) $(1)/etc/config
  $(INSTALL_DATA) files/etc/config/prometheus-node-exporter-lua-wifi-scanner $(1)/etc/config/prometheus-node-exporter-lua-wifi-scanner
  $(INSTALL_DATA) files/etc/config/prometheus-node-exporter-lua $(1)/etc/config/prometheus-node-exporter-lua
endef

$(eval $(call BuildPackage,$(PKG_NAME)))
