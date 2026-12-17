import AppKit
let a = CommandLine.arguments
let src = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: a[1])))!
let n = 512
func rep() -> (CGContext, UnsafeMutablePointer<UInt8>) {
    let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n*4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return (c, c.data!.assumingMemoryBound(to: UInt8.self))
}
func hsl(_ r: Double,_ g: Double,_ b: Double)->(Double,Double,Double){let mx=max(r,g,b),mn=min(r,g,b),l=(mx+mn)/2,d=mx-mn;if d<1e-6{return(0,0,l)};let s=d/(1-abs(2*l-1));var h:Double;if mx==r{h=((g-b)/d).truncatingRemainder(dividingBy:6)}else if mx==g{h=(b-r)/d+2}else{h=(r-g)/d+4};h/=6;if h<0{h+=1};return(h,s,l)}
func rgb(_ h: Double,_ s: Double,_ l: Double)->(Double,Double,Double){let c=(1-abs(2*l-1))*s,x=c*(1-abs((h*6).truncatingRemainder(dividingBy:2)-1)),m=l-c/2;let t:(Double,Double,Double);switch Int(h*6)%6{case 0:t=(c,x,0);case 1:t=(x,c,0);case 2:t=(0,c,x);case 3:t=(0,x,c);case 4:t=(x,0,c);default:t=(c,0,x)};return(t.0+m,t.1+m,t.2+m)}
func sm(_ a: Double,_ b: Double,_ x: Double)->Double{let t=min(max((x-a)/(b-a),0),1);return t*t*(3-2*t)}
let kinds: [(String,(Double,Double,Double)->(Double,Double,Double))] = [
 ("opal",{r,g,b in (r,g,b)}),
 // Warm: every hue folded between red and gold.
 ("fire",{r,g,b in
   // blue part cools to deep red, green/yellow part to gold
   let warm = 0.5+(g-b)*1.4+(r-b)*0.45, t=min(max(warm,0),1)
   let lum=0.3*r+0.59*g+0.11*b, shine=sm(0.88,0.97,lum)
   let c=rgb((0.995+0.115*t).truncatingRemainder(dividingBy:1),0.86,0.53+0.10*t)
   return(c.0+(1-c.0)*shine*0.85,c.1+(0.97-c.1)*shine*0.85,c.2+(0.9-c.2)*shine*0.85)}),
 // Dark body, the same play of color glowing in it.
 ("black",{r,g,b in
   let lum=0.3*r+0.59*g+0.11*b, shine=sm(0.88,0.97,lum)
   let k=2.7, m=(r+g+b)/3
   let R=min(max(0.23+(r-m)*k*0.62,0.03),0.95),G=min(max(0.19+(g-m)*k*0.62,0.03),0.95),B=min(max(0.30+(b-m)*k*0.62,0.05),0.95)
   return(R+(0.9-R)*shine*0.55,G+(0.92-G)*shine*0.55,B+(1-B)*shine*0.55)}),
 // Milk white, a breath of color left.
 ("moon",{r,g,b in
   let m=(r+g+b)/3, shine=sm(0.88,0.97,0.3*r+0.59*g+0.11*b), k=0.34
   let base=0.80+(m-0.75)*0.5
   let R=base+(r-m)*k,G=base+(g-m)*k+0.015,B=base+(b-m)*k+0.05
   return(min(R+(1-R)*shine,1),min(G+(1-G)*shine,1),min(B+(1-B)*shine,1))}),
]
for (name,f) in kinds {
  let (c,p)=rep(); c.interpolationQuality = .high
  c.draw(src.cgImage!, in: CGRect(x:0,y:0,width:n,height:n))
  for i in 0..<(n*n){let o=i*4,al=Double(p[o+3])/255;if al<=0{continue}
    let q=f(min(Double(p[o])/255/al,1),min(Double(p[o+1])/255/al,1),min(Double(p[o+2])/255/al,1))
    p[o]=UInt8(max(0,min(1,q.0))*al*255);p[o+1]=UInt8(max(0,min(1,q.1))*al*255);p[o+2]=UInt8(max(0,min(1,q.2))*al*255)}
  try! NSBitmapImageRep(cgImage:c.makeImage()!).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:a[2]+"/\(name).png"))
}
// a look at all of them on plates
let plates=["F4F5FA","1D1B25","E8DFCF","5B7FE0","7A5CD6","2F6B57","E9A23B","E56A5E"]
let cs=150,W=cs*plates.count,H=cs*kinds.count
let s=CGContext(data:nil,width:W,height:H,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
s.setFillColor(CGColor(gray:0.45,alpha:1));s.fill(CGRect(x:0,y:0,width:W,height:H))
for (y,k) in kinds.enumerated(){let im=NSBitmapImageRep(data:try! Data(contentsOf:URL(fileURLWithPath:a[2]+"/\(k.0).png")))!.cgImage!
 for (x,h) in plates.enumerated(){let v=Int(h,radix:16)!;let r=CGRect(x:x*cs+12,y:(kinds.count-1-y)*cs+12,width:126,height:126)
  s.addPath(CGPath(roundedRect:r,cornerWidth:29,cornerHeight:29,transform:nil));s.setFillColor(CGColor(srgbRed:Double(v>>16)/255,green:Double(v>>8&255)/255,blue:Double(v&255)/255,alpha:1));s.fillPath()
  s.draw(im,in:r.insetBy(dx:4,dy:4))}}
try! NSBitmapImageRep(cgImage:s.makeImage()!).representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:a[2]+"/sheet.png"))
