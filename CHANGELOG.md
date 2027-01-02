# Changelog

## [0.13.0](https://github.com/nicknisi/knurl/compare/v0.12.0...v0.13.0) (2027-01-02)


### Features

* add in-app update check/install and open Settings on app launch ([#34](https://github.com/nicknisi/knurl/issues/34)) ([ae10e22](https://github.com/nicknisi/knurl/commit/ae10e223fd9994e2f39b99da467b42224eb20677))
* add website, full docs, hosted install script, and macOS DMG packaging ([#36](https://github.com/nicknisi/knurl/issues/36)) ([85a8bdc](https://github.com/nicknisi/knurl/commit/85a8bdcee5b42f5f588c43bf8acb1405a05117b9))

## [0.12.0](https://github.com/nicknisi/knurl/compare/v0.11.1...v0.12.0) (2027-01-02)


### Features

* **camera:** add digital framing and async face tracking ([#31](https://github.com/nicknisi/knurl/issues/31)) ([a44bcbc](https://github.com/nicknisi/knurl/commit/a44bcbc9214694b3d086a444d1afde79291f600a))
* **gui:** drag overlays and corners on the camera preview ([#30](https://github.com/nicknisi/knurl/issues/30)) ([351126e](https://github.com/nicknisi/knurl/commit/351126ebfcba4450a86e953441f5e739d5ae82b9))


### Bug Fixes

* **camera:** cap per-frame tracker dt and guard Vision stats by epoch ([#32](https://github.com/nicknisi/knurl/issues/32)) ([af91d5b](https://github.com/nicknisi/knurl/commit/af91d5b94e98d66e5c766c36f2a3dc72612e0dba))

## [0.11.1](https://github.com/nicknisi/knurl/compare/v0.11.0...v0.11.1) (2027-01-02)


### Bug Fixes

* **camera:** restore live video, repair source IDs and support optional 60 fps ([#28](https://github.com/nicknisi/knurl/issues/28)) ([ee77cf6](https://github.com/nicknisi/knurl/commit/ee77cf65fc97efc2629d42bd7d6fc191cb6393e5))

## [0.11.0](https://github.com/nicknisi/knurl/compare/v0.10.0...v0.11.0) (2027-01-02)


### Features

* **camera:** embed live preview in Settings, redesign Scene Studio and fix clamshell/USB IDs ([#25](https://github.com/nicknisi/knurl/issues/25)) ([7331004](https://github.com/nicknisi/knurl/commit/7331004bd13ddf76e7b6e73d256a99dcf9e9b442))


### Bug Fixes

* **camera:** pass CMIO sink queue callback and use per-device USB serials ([#27](https://github.com/nicknisi/knurl/issues/27)) ([5b81b8f](https://github.com/nicknisi/knurl/commit/5b81b8f4d04a7db05eeb080553a2e88f48e1214e))

## [0.10.0](https://github.com/nicknisi/knurl/compare/v0.9.1...v0.10.0) (2027-01-02)


### Features

* **camera:** add multi-res pipeline, overlays, UVC controls and built-in fallback ([#22](https://github.com/nicknisi/knurl/issues/22)) ([4a0c9cb](https://github.com/nicknisi/knurl/commit/4a0c9cbb1a0521c25fae416f5904889f5ecbd34d))


### Bug Fixes

* **mx4:** add macOS elastic scroll phases and momentum physics ([#23](https://github.com/nicknisi/knurl/issues/23)) ([b8e1d63](https://github.com/nicknisi/knurl/commit/b8e1d63dcd3217e56a85548f84aa3e5d30ded97d))

## [0.9.1](https://github.com/nicknisi/knurl/compare/v0.9.0...v0.9.1) (2027-01-02)


### Bug Fixes

* correct MX Master 4 wheel directions and apply settings without Save ([#20](https://github.com/nicknisi/knurl/issues/20)) ([c2c1e71](https://github.com/nicknisi/knurl/commit/c2c1e71a1cedc9f18b6c7dd85a212eef13bab2ae))

## [0.9.0](https://github.com/nicknisi/knurl/compare/v0.8.0...v0.9.0) (2027-01-01)


### Features

* **mx4:** restore thumb swipes, clarify direction and add version-aware restart ([#18](https://github.com/nicknisi/knurl/issues/18)) ([a4dcbfc](https://github.com/nicknisi/knurl/commit/a4dcbfc4f84f2438db5e334642b905968d47f9d1))

## [0.8.0](https://github.com/nicknisi/knurl/compare/v0.7.0...v0.8.0) (2027-01-01)


### Features

* narwhal icon and a redesigned editor ([#16](https://github.com/nicknisi/knurl/issues/16)) ([6947e27](https://github.com/nicknisi/knurl/commit/6947e2793437a48a365afcfbadeb6d1f1d8e2046))

## [0.7.0](https://github.com/nicknisi/knurl/compare/v0.6.0...v0.7.0) (2027-01-01)


### Features

* **mx4:** add smooth hi-res scrolling, full MX Master 4 hardware sliders, and macOS fixes ([#14](https://github.com/nicknisi/knurl/issues/14)) ([b97e385](https://github.com/nicknisi/knurl/commit/b97e385fc6e9bfffb9b78ff95a88e9c46918f250))

## [0.6.0](https://github.com/nicknisi/knurl/compare/v0.5.0...v0.6.0) (2027-01-01)


### Features

* **gui:** add visual MX Master 4 and AU05 control mapper with shortcut recorder ([#11](https://github.com/nicknisi/knurl/issues/11)) ([b15e296](https://github.com/nicknisi/knurl/commit/b15e29611b41ef800927343d83dd962c7f242629))

## [0.5.0](https://github.com/nicknisi/knurl/compare/v0.4.0...v0.5.0) (2027-01-01)


### Features

* give Knurl a command guide and actionable CLI errors ([#9](https://github.com/nicknisi/knurl/issues/9)) ([426c9ae](https://github.com/nicknisi/knurl/commit/426c9aec45136445e9e892a36417a0ab7bd063d6))

## [0.4.0](https://github.com/nicknisi/knurl/compare/v0.3.0...v0.4.0) (2027-01-01)


### Features

* add an optional virtual camera with automatic source reconnect ([#4](https://github.com/nicknisi/knurl/issues/4)) ([eec78f6](https://github.com/nicknisi/knurl/commit/eec78f69f3bb2c125aecc05f428c4d64eed35dc6))
* integrate Knurl Camera, desktop controls and Linux packages ([#7](https://github.com/nicknisi/knurl/issues/7)) ([f651370](https://github.com/nicknisi/knurl/commit/f6513700e91c23c7c3dae899a423d921bb1aada2))

## [0.3.0](https://github.com/nicknisi/knurl/compare/v0.2.0...v0.3.0) (2026-12-31)


### Features

* offer default AU05 and MX Master 4 profiles when devices connect ([5ed1216](https://github.com/nicknisi/knurl/commit/5ed12167daf737883ca90eff85f4c857a3ce94a1))

## [0.2.0](https://github.com/nicknisi/knurl/compare/v0.1.0...v0.2.0) (2026-12-31)


### Features

* discover and remember Key Lights on first use and default commands to all lights ([99d4a2c](https://github.com/nicknisi/knurl/commit/99d4a2cca89c70a29af69776e910bd8c59c583ae))
