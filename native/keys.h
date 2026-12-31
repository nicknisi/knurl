#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <signal.h>

#define AU_VENDOR 0xfff1
#define AU_PRODUCT 0x00dd
#define WHEEL_UP 256
#define WHEEL_DOWN 257
#define LOST 258

static volatile sig_atomic_t stopped;
static void stop(int sig) { (void)sig; stopped = 1; }

static void handle_signals(void) {
    struct sigaction action = { .sa_handler = stop };
    sigemptyset(&action.sa_mask);
    sigaction(SIGINT, &action, NULL);
    sigaction(SIGTERM, &action, NULL);
}

// USB keyboard usage -> platform virtual key, not a localized character.
#ifdef __APPLE__
#define K(id, mac, ev) [id] = kVK_##mac
#else
#define K(id, mac, ev) [id] = KEY_##ev
#endif
static const uint16_t codes[256] = {
    K(4, ANSI_A, A), K(5, ANSI_B, B), K(6, ANSI_C, C), K(7, ANSI_D, D),
    K(8, ANSI_E, E), K(9, ANSI_F, F), K(10, ANSI_G, G), K(11, ANSI_H, H),
    K(12, ANSI_I, I), K(13, ANSI_J, J), K(14, ANSI_K, K), K(15, ANSI_L, L),
    K(16, ANSI_M, M), K(17, ANSI_N, N), K(18, ANSI_O, O), K(19, ANSI_P, P),
    K(20, ANSI_Q, Q), K(21, ANSI_R, R), K(22, ANSI_S, S), K(23, ANSI_T, T),
    K(24, ANSI_U, U), K(25, ANSI_V, V), K(26, ANSI_W, W), K(27, ANSI_X, X),
    K(28, ANSI_Y, Y), K(29, ANSI_Z, Z), K(30, ANSI_1, 1), K(31, ANSI_2, 2),
    K(32, ANSI_3, 3), K(33, ANSI_4, 4), K(34, ANSI_5, 5), K(35, ANSI_6, 6),
    K(36, ANSI_7, 7), K(37, ANSI_8, 8), K(38, ANSI_9, 9), K(39, ANSI_0, 0),
    K(40, Return, ENTER), K(41, Escape, ESC), K(42, Delete, BACKSPACE),
    K(43, Tab, TAB), K(44, Space, SPACE), K(45, ANSI_Minus, MINUS),
    K(46, ANSI_Equal, EQUAL), K(47, ANSI_LeftBracket, LEFTBRACE),
    K(48, ANSI_RightBracket, RIGHTBRACE), K(49, ANSI_Backslash, BACKSLASH),
    K(51, ANSI_Semicolon, SEMICOLON), K(52, ANSI_Quote, APOSTROPHE),
    K(53, ANSI_Grave, GRAVE), K(54, ANSI_Comma, COMMA),
    K(55, ANSI_Period, DOT), K(56, ANSI_Slash, SLASH),
    K(58, F1, F1), K(59, F2, F2), K(60, F3, F3), K(61, F4, F4),
    K(62, F5, F5), K(63, F6, F6), K(64, F7, F7), K(65, F8, F8),
    K(66, F9, F9), K(67, F10, F10), K(68, F11, F11), K(69, F12, F12),
    K(74, Home, HOME), K(75, PageUp, PAGEUP), K(76, ForwardDelete, DELETE),
    K(77, End, END), K(78, PageDown, PAGEDOWN), K(79, RightArrow, RIGHT),
    K(80, LeftArrow, LEFT), K(81, DownArrow, DOWN), K(82, UpArrow, UP),
    K(104, F13, F13), K(105, F14, F14), K(106, F15, F15), K(107, F16, F16),
    K(108, F17, F17), K(109, F18, F18), K(110, F19, F19), K(111, F20, F20),
    K(224, Control, LEFTCTRL), K(225, Shift, LEFTSHIFT),
    K(226, Option, LEFTALT), K(227, Command, LEFTMETA),
    K(228, RightControl, RIGHTCTRL), K(229, RightShift, RIGHTSHIFT),
    K(230, RightOption, RIGHTALT), K(231, RightCommand, RIGHTMETA),
    K(232, Function, FN),
};
#undef K
