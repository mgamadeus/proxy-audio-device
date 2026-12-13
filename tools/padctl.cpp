// padctl: command line configuration for Proxy Audio Device.
// Uses the same box-name protocol as the settings app.
//
//   padctl status
//   padctl set-output <part of device name>
//   padctl buffer <frames>
//   padctl default-output <part of device name>
#include "AudioDevice.h"

#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CoreFoundation.h>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <unistd.h>

static const char *kBoxUID = "ProxyAudioBox_UID";
// Mirrors ProxyAudioDevice::ConfigType.
enum { kConfigOutputDevice = 1, kConfigBufferFrameSize = 2, kConfigDeviceName = 3 };

static std::string toStd(CFStringRef s) {
    if (!s) {
        return "";
    }
    CFIndex size = CFStringGetMaximumSizeForEncoding(CFStringGetLength(s), kCFStringEncodingUTF8) + 1;
    std::string buffer((size_t)size, '\0');
    if (!CFStringGetCString(s, &buffer[0], size, kCFStringEncodingUTF8)) {
        return "";
    }
    buffer.resize(strlen(buffer.c_str()));
    return buffer;
}

static AudioDeviceID box() {
    CFStringRef uid = CFStringCreateWithCString(NULL, kBoxUID, kCFStringEncodingUTF8);
    AudioDeviceID result = AudioDevice::audioDeviceIDForBoxUID(uid);
    CFRelease(uid);
    return result;
}

static std::string readConfig(AudioDeviceID proxyBox, SInt32 type) {
    AudioDevice::setIdentifyValue(proxyBox, -type);
    CFStringRef value = AudioDevice::copyObjectName(proxyBox);
    std::string result = toStd(value);
    if (value) {
        CFRelease(value);
    }
    return result;
}

static void writeConfig(AudioDeviceID proxyBox, const std::string &keyValue) {
    CFStringRef value = CFStringCreateWithCString(NULL, keyValue.c_str(), kCFStringEncodingUTF8);
    AudioDevice::setObjectName(proxyBox, value);
}

static AudioObjectID findByName(const std::string &part, bool includeProxy) {
    for (AudioObjectID device : AudioDevice::allAudioDevices()) {
        CFStringRef name = AudioDevice::copyObjectName(device);
        std::string n = toStd(name);
        if (name) {
            CFRelease(name);
        }
        AudioObjectPropertyAddress streams = {
            kAudioDevicePropertyStreams, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain};
        UInt32 size = 0;
        AudioObjectGetPropertyDataSize(device, &streams, 0, NULL, &size);
        if (size == 0 || n.find(part) == std::string::npos) {
            continue;
        }
        if (!includeProxy && n.find("Proxy Audio Device") != std::string::npos) {
            continue;
        }
        return device;
    }
    return kAudioObjectUnknown;
}

int main(int argc, char **argv) {
    std::string command = argc > 1 ? argv[1] : "status";
    AudioDeviceID proxyBox = box();

    if (command == "default-output" && argc > 2) {
        AudioObjectID device = findByName(argv[2], true);
        if (device == kAudioObjectUnknown) {
            fprintf(stderr, "no output device matching '%s'\n", argv[2]);
            return 1;
        }
        for (AudioObjectPropertySelector selector :
             {kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice}) {
            AudioObjectPropertyAddress address = {
                selector, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
            OSStatus err = AudioObjectSetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, sizeof(device), &device);
            if (err != noErr) {
                fprintf(stderr, "could not set default output: %d\n", (int)err);
                return 1;
            }
        }
        printf("default output set\n");
        return 0;
    }

    if (proxyBox == kAudioObjectUnknown) {
        fprintf(stderr, "Proxy Audio Device not found (driver not installed?)\n");
        return 1;
    }
    if (!AudioDevice::setIdentifyValue(proxyBox, getpid())) {
        fprintf(stderr, "could not register as configurator\n");
        return 1;
    }

    if (command == "set-output" && argc > 2) {
        AudioObjectID device = findByName(argv[2], false);
        if (device == kAudioObjectUnknown) {
            fprintf(stderr, "no output device matching '%s'\n", argv[2]);
            return 1;
        }
        CFStringRef uid = AudioDevice::copyDeviceUID(device);
        writeConfig(proxyBox, "outputDevice=" + toStd(uid));
        usleep(300000);
    } else if (command == "buffer" && argc > 2) {
        writeConfig(proxyBox, std::string("outputDeviceBufferFrameSize=") + argv[2]);
        usleep(300000);
    } else if (command != "status") {
        fprintf(stderr, "usage: padctl status | set-output <name> | buffer <frames> | default-output <name>\n");
        return 2;
    }

    printf("device name:   %s\n", readConfig(proxyBox, kConfigDeviceName).c_str());
    printf("output device: %s\n", readConfig(proxyBox, kConfigOutputDevice).c_str());
    printf("buffer frames: %s\n", readConfig(proxyBox, kConfigBufferFrameSize).c_str());
    return 0;
}
