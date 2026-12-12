/*
 * check.js — 编译前先确认目标 App 到底走哪个摄像头接口
 *
 *   frida -U -f <bundleId> -l check.js
 *
 * 输出解读：
 *   setSampleBufferDelegate 出现  → 走 ① 帧流替换，装插件就有效
 *   只有 layoutSublayers 刷屏     → 走 ② 预览层，仍然有效（画面被 AVPlayerLayer 盖住）
 *   两个都没有                    → 该 App 没直接用 AVFoundation 摄像头（可能被 SDK 封装或走独立进程）
 */
if (!ObjC.available) {
    console.log('[-] 当前进程没有 ObjC 运行时');
} else {
    const log = (s) => console.log('[vcam-check] ' + s);

    function hookMethod(cls, sel, tag, onEnter) {
        try {
            const m = ObjC.classes[cls][sel];
            if (!m) { log('skip ' + cls + ' ' + sel + ' (无此方法)'); return; }
            Interceptor.attach(m.implementation, { onEnter: onEnter || function () {} });
            log(' hooked ' + cls + ' ' + sel + '  [' + tag + ']');
        } catch (e) {
            log('fail ' + cls + ' ' + sel + ' : ' + e);
        }
    }

    let frames = 0, layouts = 0, photos = 0, movies = 0;

    hookMethod('AVCaptureVideoDataOutput', '- setSampleBufferDelegate:queue:', '帧流', function (args) {
        frames++;
        const d = args[2];
        log('帧流#' + frames + ' delegate=' + (d.isNull() ? 'nil' : new ObjC.Object(d).$className));
    });

    hookMethod('AVCaptureVideoPreviewLayer', '- layoutSublayers', '预览层', function () {
        if (layouts++ % 30 === 0) log('预览层 layout 次数=' + layouts);
    });

    hookMethod('AVCapturePhotoOutput', '- capturePhotoWithSettings:delegate:', '拍照', function () {
        log('拍照调用 #' + (++photos));
    });

    hookMethod('AVCaptureMovieFileOutput', '- startRecordingToOutputFileURL:recordingDelegate:', '录像', function (args) {
        movies++;
        try {
            const url = new ObjC.Object(args[2]);
            log('录像 #' + movies + ' → ' + url.path());
        } catch (e) { log('录像 #' + movies); }
    });

    setTimeout(function () {
        console.log('');
        log('=== 汇总 ===');
        log('帧流 setSampleBufferDelegate : ' + frames);
        log('预览层 layoutSublayers       : ' + layouts);
        log('拍照 capturePhoto            : ' + photos);
        log('录像 startRecording          : ' + movies);
    }, 15000);
}
