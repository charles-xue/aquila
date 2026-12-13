import { useState, useEffect, type ReactNode } from 'react'
import { communitySignIn, isLoggedIn, subscribeConsumerSession } from '@simultrans/ui-shared/src/lib/consumerSession'
import { useAppLanguage } from '../lib/AppLanguageProvider'
export default function ConsumerGate({children}:{children:ReactNode}) {
 const {translate}=useAppLanguage()
 const [signedIn,setSignedIn]=useState(isLoggedIn)
 const [password,setPassword]=useState('')
 const [error,setError]=useState('')
 const [busy,setBusy]=useState(false)
 useEffect(()=>subscribeConsumerSession(()=>setSignedIn(isLoggedIn())),[])
 if(signedIn)return <>{children}</>
 return <main className="community-login"><form onSubmit={async event=>{event.preventDefault();if(busy)return;setError('');setBusy(true);try{if(await communitySignIn(password)){setSignedIn(true);setPassword('')}else setError('部署密码不正确')}catch{setError('无法连接后端，请稍后重试')}finally{setBusy(false)}}}>
 <h1>{translate('Luna 同传')}</h1><p>{translate('登录您自己部署的社区版工作区')}</p><label htmlFor="deployment-password">{translate('部署密码')}</label><input id="deployment-password" type="password" autoComplete="current-password" required value={password} onChange={e=>setPassword(e.target.value)} />
 <button disabled={busy}>{busy?translate('正在登录…'):translate('进入工作区')}</button>{error&&<p role="alert">{translate(error)}</p>}<p>{translate('首次启动后运行')} <code>docker compose exec backend cat /data/admin-password</code> {translate('查看自动生成的密码。')}</p><a href="/welcome/">{translate('产品介绍')}</a></form></main>
}
