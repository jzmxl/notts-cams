import coremltools as ct,numpy as np,onnxruntime as ort,subprocess,sys
from PIL import Image
sys.path.insert(0,'.')
H,W=384,640
def boxes(o):
    o=o[o[:,4]>.3];b=np.concatenate([o[:,:2]-o[:,2:4]/2,o[:,:2]+o[:,2:4]/2],1);k=[]
    for j in np.argsort(-o[:,4]):
        ok=True
        for z in k:
            A,B=b[j],b[z];I=max(0,min(A[2],B[2])-max(A[0],B[0]))*max(0,min(A[3],B[3])-max(A[1],B[1]));ok&=I/((A[2]-A[0])*(A[3]-A[1])+(B[2]-B[0])*(B[3]-B[1])-I)<.5
        if ok:k.append(j)
    return len(k)
ims={}
for c in (12,21,20,8,2):
    subprocess.run(['curl','-sS','-o',f'{c}.jpg',f'https://data.nottinghamtravelwise.org.uk/images{c}.jpg']);i=Image.open(f'{c}.jpg').convert('RGB');i=i.crop((0,21,i.width,i.height-21));r=min(W/i.width,H/i.height);q=i.resize((int(i.width*r),int(i.height*r)));a=Image.new('RGB',(W,H),(114,)*3);a.paste(q,(0,0));ims[c]=a
s=ort.InferenceSession('yolox_s.onnx')
def grid():
    g=[];st=[]
    for k in (8,16,32):
        y,x=np.meshgrid(np.arange(640//k),np.arange(640//k),indexing='ij');g.append(np.stack([x,y],-1).reshape(-1,2));st.append(np.full(((640//k)**2,1),k))
    return np.concatenate(g),np.concatenate(st)
G,S=grid()
for c,a in ims.items():
    x=np.full((640,640,3),114,np.float32);x[:H]=np.asarray(a,np.float32)[:,:,::-1];o=s.run(None,{s.get_inputs()[0].name:x.transpose(2,0,1)[None]})[0][0]
    p=np.concatenate([(o[:,:2]+G)*S,np.exp(o[:,2:4])*S,(o[:,4:5]*o[:,[7,8,10,12]]).max(1,keepdims=True)],1);out=[f'onnx {boxes(p)}']
    for m in ('f32','f16','q8'):
        for u in ('CPU_ONLY','CPU_AND_NE','ALL'):
            try:
                r=ct.models.MLModel(f'{m}.mlpackage',compute_units=getattr(ct.ComputeUnit,u)).predict({'image':a})['found'];out.append(f'{m} {u} {boxes(r)} max {r[:,4].max():.2f} {r.shape} {r.dtype}')
            except Exception as e: out.append(f'{m} {u} ERR {str(e)[:120]}')
    print(c,' | '.join(out),flush=True)
