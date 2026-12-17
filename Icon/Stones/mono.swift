import AppKit
let a=CommandLine.arguments,n=512,cs=CGColorSpace(name:CGColorSpace.sRGB)!
let src=NSBitmapImageRep(data:try! Data(contentsOf:URL(fileURLWithPath:a[1])))!.cgImage!
for (name,rgb) in [("mono-white",(255.0,255.0,255.0)),("mono-ink",(29.0,27.0,37.0))]{
 let c=CGContext(data:nil,width:n,height:n,bitsPerComponent:8,bytesPerRow:n*4,space:cs,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
 c.interpolationQuality = .high; c.draw(src,in:CGRect(x:0,y:0,width:n,height:n))
 let p=c.data!.assumingMemoryBound(to:UInt8.self); var mx=0.0
 for i in 0..<(n*n){mx=max(mx,Double(p[i*4+3]))}
 for i in 0..<(n*n){let o=i*4; let al=min(1,Double(p[o+3])/255/0.6) // the rim is see-through: made solid
  p[o]=UInt8(rgb.0*al);p[o+1]=UInt8(rgb.1*al);p[o+2]=UInt8(rgb.2*al);p[o+3]=UInt8(255*al)}
 try! NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:a[2]+"/\(name).png"))}
