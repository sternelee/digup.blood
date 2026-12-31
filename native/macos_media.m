// macOS framework bridge for digup.blood: Vision OCR, ImageIO decode (HEIC/AVIF/RAW and
// EXIF orientation) and AudioToolbox decode of compressed audio to 16 kHz mono WAV.
#import <Foundation/Foundation.h>
#import <Vision/Vision.h>
#import <ImageIO/ImageIO.h>
#import <CoreGraphics/CoreGraphics.h>
#import <AudioToolbox/AudioToolbox.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <limits.h>

static long long write_str(NSString *text, uint8_t *out, size_t cap) {
    const char *utf8 = text.UTF8String ?: "";
    size_t len = strlen(utf8);
    if (out != NULL && cap > 0) {
        size_t n = len < cap ? len : cap;
        memcpy(out, utf8, n);
    }
    return (long long)len;
}

long long blood_digup_ocr(const uint8_t *bytes, size_t len, uint8_t *out, size_t cap) {
    @autoreleasepool {
        if (bytes == NULL || len == 0) return -1;
        CFDataRef data = CFDataCreate(kCFAllocatorDefault, bytes, (CFIndex)len);
        if (!data) return -1;
        CGImageSourceRef src = CGImageSourceCreateWithData(data, NULL);
        CFRelease(data);
        if (!src) return -1;
        CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
        CFRelease(src);
        if (!img) return -1;
        VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] init];
        req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
        req.usesLanguageCorrection = YES;
        if (@available(macOS 13.0, *)) { req.automaticallyDetectsLanguage = YES; }
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:img options:@{}];
        NSError *err = nil;
        BOOL ok = [handler performRequests:@[req] error:&err];
        CGImageRelease(img);
        if (!ok) return -1;
        NSArray<VNRecognizedTextObservation *> *obs = req.results;
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        for (VNRecognizedTextObservation *o in obs) {
            VNRecognizedText *t = [[o topCandidates:1] firstObject];
            if (t.string.length > 0) [lines addObject:t.string];
        }
        NSString *joined = [lines componentsJoinedByString:@"\n"];
        return write_str(joined, out, cap);
    }
}

long long blood_digup_imageio_decode(const uint8_t *bytes, size_t len, uint32_t max_pixel, uint8_t *rgb, size_t cap, uint32_t *out_w, uint32_t *out_h) {
    @autoreleasepool {
        if (bytes == NULL || len == 0 || out_w == NULL || out_h == NULL) return -1;
        CFDataRef data = CFDataCreate(kCFAllocatorDefault, bytes, (CFIndex)len);
        if (!data) return -1;
        CGImageSourceRef src = CGImageSourceCreateWithData(data, NULL);
        CFRelease(data);
        if (!src) return -1;
        size_t maxp = max_pixel > 0 ? (size_t)max_pixel : 16384;
        NSDictionary *opts = @{
            (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (id)kCGImageSourceThumbnailMaxPixelSize: @(maxp),
            (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
            (id)kCGImageSourceShouldCacheImmediately: @YES,
        };
        CGImageRef img = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opts);
        if (!img) img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
        CFRelease(src);
        if (!img) return -1;
        size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
        if (w == 0 || h == 0) { CGImageRelease(img); return -1; }
        *out_w = (uint32_t)w;
        *out_h = (uint32_t)h;
        long long need = (long long)(w * h * 3);
        if (rgb == NULL || cap < w * h * 3) { CGImageRelease(img); return need; }
        size_t bpr = w * 4;
        uint8_t *rgba = (uint8_t *)calloc(h, bpr);
        if (!rgba) { CGImageRelease(img); return -1; }
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx = CGBitmapContextCreate(rgba, w, h, 8, bpr, cs, kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(cs);
        if (!ctx) { free(rgba); CGImageRelease(img); return -1; }
        CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
        CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), img);
        CGContextRelease(ctx);
        CGImageRelease(img);
        for (size_t i = 0; i < w * h; i++) {
            rgb[i * 3] = rgba[i * 4];
            rgb[i * 3 + 1] = rgba[i * 4 + 1];
            rgb[i * 3 + 2] = rgba[i * 4 + 2];
        }
        free(rgba);
        return need;
    }
}

long long blood_digup_audio_wav(const uint8_t *path, size_t len, uint8_t *out, size_t cap) {
    @autoreleasepool {
        if (path == NULL || len == 0) return -1;
        char *cpath = (char *)malloc(len + 1);
        if (!cpath) return -1;
        memcpy(cpath, path, len);
        cpath[len] = 0;
        char resolved[PATH_MAX];
        char *use = realpath(cpath, resolved);
        if (use == NULL) use = cpath;
        CFURLRef url = CFURLCreateFromFileSystemRepresentation(kCFAllocatorDefault, (const UInt8 *)use, (CFIndex)strlen(use), false);
        free(cpath);
        if (!url) return -1;
        ExtAudioFileRef ext = NULL;
        OSStatus st = ExtAudioFileOpenURL(url, &ext);
        CFRelease(url);
        if (st != noErr || ext == NULL) return -1;
        AudioStreamBasicDescription client;
        memset(&client, 0, sizeof(client));
        client.mSampleRate = 16000.0;
        client.mFormatID = kAudioFormatLinearPCM;
        client.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked;
        client.mBytesPerPacket = 2;
        client.mFramesPerPacket = 1;
        client.mBytesPerFrame = 2;
        client.mChannelsPerFrame = 1;
        client.mBitsPerChannel = 16;
        st = ExtAudioFileSetProperty(ext, kExtAudioFileProperty_ClientDataFormat, sizeof(client), &client);
        if (st != noErr) { ExtAudioFileDispose(ext); return -1; }
        size_t chunk = 8192;
        int16_t *tmp = (int16_t *)malloc(chunk * sizeof(int16_t));
        if (!tmp) { ExtAudioFileDispose(ext); return -1; }
        int16_t *all = NULL;
        size_t total = 0;
        size_t alloc = 0;
        for (;;) {
            AudioBufferList abl;
            abl.mNumberBuffers = 1;
            abl.mBuffers[0].mNumberChannels = 1;
            abl.mBuffers[0].mDataByteSize = (UInt32)(chunk * sizeof(int16_t));
            abl.mBuffers[0].mData = tmp;
            UInt32 frames = (UInt32)chunk;
            st = ExtAudioFileRead(ext, &frames, &abl);
            if (st != noErr) { free(tmp); free(all); ExtAudioFileDispose(ext); return -1; }
            if (frames == 0) break;
            if (total + frames > alloc) {
                alloc = (total + frames) * 2 + 4096;
                all = (int16_t *)realloc(all, alloc * sizeof(int16_t));
                if (!all) { free(tmp); ExtAudioFileDispose(ext); return -1; }
            }
            memcpy(all + total, tmp, (size_t)frames * sizeof(int16_t));
            total += frames;
        }
        free(tmp);
        ExtAudioFileDispose(ext);
        long long need = 44 + (long long)total * 2;
        if (out == NULL || cap < (size_t)need) { free(all); return need; }
        uint8_t *h = out;
        memcpy(h, "RIFF", 4);
        uint32_t riff = (uint32_t)(36 + total * 2);
        memcpy(h + 4, &riff, 4);
        memcpy(h + 8, "WAVEfmt ", 8);
        uint32_t fmtsz = 16;
        memcpy(h + 16, &fmtsz, 4);
        uint16_t fmt = 1;
        memcpy(h + 20, &fmt, 2);
        uint16_t ch = 1;
        memcpy(h + 22, &ch, 2);
        uint32_t sr = 16000;
        memcpy(h + 24, &sr, 4);
        uint32_t br = 32000;
        memcpy(h + 28, &br, 4);
        uint16_t ba = 2;
        memcpy(h + 32, &ba, 2);
        uint16_t bits = 16;
        memcpy(h + 34, &bits, 2);
        memcpy(h + 36, "data", 4);
        uint32_t dsz = (uint32_t)(total * 2);
        memcpy(h + 40, &dsz, 4);
        memcpy(h + 44, all, total * 2);
        free(all);
        return need;
    }
}

long long blood_digup_pdf_page_count(const uint8_t *bytes, size_t len) {
    @autoreleasepool {
        if (bytes == NULL || len == 0) return -1;
        CFDataRef data = CFDataCreate(kCFAllocatorDefault, bytes, (CFIndex)len);
        if (!data) return -1;
        CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
        CFRelease(data);
        if (!provider) return -1;
        CGPDFDocumentRef doc = CGPDFDocumentCreateWithProvider(provider);
        CFRelease(provider);
        if (!doc) return -1;
        size_t n = CGPDFDocumentGetNumberOfPages(doc);
        CGPDFDocumentRelease(doc);
        return (long long)n;
    }
}

long long blood_digup_pdf_render_page(const uint8_t *bytes, size_t len, uint32_t page_index, uint32_t max_pixel, uint8_t *rgb, size_t cap, uint32_t *out_w, uint32_t *out_h) {
    @autoreleasepool {
        if (bytes == NULL || len == 0 || out_w == NULL || out_h == NULL) return -1;
        CFDataRef data = CFDataCreate(kCFAllocatorDefault, bytes, (CFIndex)len);
        if (!data) return -1;
        CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
        CFRelease(data);
        if (!provider) return -1;
        CGPDFDocumentRef doc = CGPDFDocumentCreateWithProvider(provider);
        CFRelease(provider);
        if (!doc) return -1;
        size_t np = CGPDFDocumentGetNumberOfPages(doc);
        if ((size_t)page_index >= np) { CGPDFDocumentRelease(doc); return -1; }
        CGPDFPageRef page = CGPDFDocumentGetPage(doc, (size_t)page_index + 1);
        if (!page) { CGPDFDocumentRelease(doc); return -1; }
        CGRect box = CGPDFPageGetBoxRect(page, kCGPDFCropBox);
        if (box.size.width <= 0 || box.size.height <= 0) box = CGPDFPageGetBoxRect(page, kCGPDFMediaBox);
        double bw = box.size.width, bh = box.size.height;
        if (bw <= 0 || bh <= 0) { CGPDFDocumentRelease(doc); return -1; }
        int rot = ((CGPDFPageGetRotationAngle(page) % 360) + 360) % 360;
        double rw = (rot == 90 || rot == 270) ? bh : bw;
        double rh = (rot == 90 || rot == 270) ? bw : bh;
        double maxp = max_pixel > 0 ? (double)max_pixel : 1400.0;
        double scale = maxp / (rw > rh ? rw : rh);
        if (scale <= 0.0) scale = 1.0;
        size_t ow = (size_t)(rw * scale + 0.5), oh = (size_t)(rh * scale + 0.5);
        if (ow == 0 || oh == 0) { CGPDFDocumentRelease(doc); return -1; }
        *out_w = (uint32_t)ow;
        *out_h = (uint32_t)oh;
        long long need = (long long)(ow * oh * 3);
        if (rgb == NULL || cap < ow * oh * 3) { CGPDFDocumentRelease(doc); return need; }
        size_t bpr = ow * 4;
        uint8_t *rgba = (uint8_t *)calloc(oh, bpr);
        if (!rgba) { CGPDFDocumentRelease(doc); return -1; }
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx = CGBitmapContextCreate(rgba, ow, oh, 8, bpr, cs, kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(cs);
        if (!ctx) { free(rgba); CGPDFDocumentRelease(doc); return -1; }
        CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
        CGContextFillRect(ctx, CGRectMake(0, 0, (CGFloat)ow, (CGFloat)oh));
        CGRect target = CGRectMake(0, 0, (CGFloat)ow, (CGFloat)oh);
        CGAffineTransform tf = CGPDFPageGetDrawingTransform(page, kCGPDFCropBox, target, 0, true);
        CGContextConcatCTM(ctx, tf);
        CGContextDrawPDFPage(ctx, page);
        CGContextRelease(ctx);
        CGPDFDocumentRelease(doc);
        for (size_t i = 0; i < ow * oh; i++) {
            rgb[i * 3] = rgba[i * 4];
            rgb[i * 3 + 1] = rgba[i * 4 + 1];
            rgb[i * 3 + 2] = rgba[i * 4 + 2];
        }
        free(rgba);
        return need;
    }
}

long long blood_digup_ocr_rgb(const uint8_t *rgb, size_t len, uint32_t width, uint32_t height, uint8_t *out, size_t cap) {
    @autoreleasepool {
        if (rgb == NULL || width == 0 || height == 0) return -1;
        size_t w = width, h = height;
        if (len < w * h * 3) return -1;
        size_t bpr = w * 4;
        uint8_t *rgba = (uint8_t *)calloc(h, bpr);
        if (!rgba) return -1;
        for (size_t i = 0; i < w * h; i++) {
            rgba[i * 4] = rgb[i * 3];
            rgba[i * 4 + 1] = rgb[i * 3 + 1];
            rgba[i * 4 + 2] = rgb[i * 3 + 2];
            rgba[i * 4 + 3] = 255;
        }
        CFDataRef data = CFDataCreate(kCFAllocatorDefault, rgba, (CFIndex)(h * bpr));
        free(rgba);
        if (!data) return -1;
        CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
        CFRelease(data);
        if (!provider) return -1;
        CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGImageRef img = CGImageCreate(w, h, 8, 32, bpr, cs, kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big, provider, NULL, false, kCGRenderingIntentDefault);
        CGColorSpaceRelease(cs);
        CGDataProviderRelease(provider);
        if (!img) return -1;
        VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] init];
        req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
        req.usesLanguageCorrection = YES;
        if (@available(macOS 13.0, *)) { req.automaticallyDetectsLanguage = YES; }
        VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:img options:@{}];
        NSError *err = nil;
        BOOL ok = [handler performRequests:@[req] error:&err];
        CGImageRelease(img);
        if (!ok) return -1;
        NSArray<VNRecognizedTextObservation *> *obs = req.results;
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        for (VNRecognizedTextObservation *o in obs) {
            VNRecognizedText *t = [[o topCandidates:1] firstObject];
            if (t.string.length > 0) [lines addObject:t.string];
        }
        return write_str([lines componentsJoinedByString:@"\n"], out, cap);
    }
}
