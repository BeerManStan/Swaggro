// C-only boundary: the Ashita SDK uses Microsoft C++ ABI; the private runtime
// and arithmetic engine use the bundled GNU C++ runtime. No C++ object crosses.
#pragma once
extern "C" {
int sp_runtime_start(const char* dll, const char* install);
void sp_runtime_stop();
int sp_runtime_event(const char* name, const char* text, unsigned id);
int sp_runtime_busy();
void sp_message(const char* text);
void sp_cancel();
}
