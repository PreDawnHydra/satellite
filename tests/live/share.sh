# Shared values: source lib.sh first.   values <copy>: money, mail, orders, upgrades sum ...   same_values <a> <b>
values() { echo 'local c=VotVMP.session.share.core; if not c then P("none") return end for i,f in ipairs(c.fields) do local v=c.w.get(f.name); local s=0; local t=table.concat(v or {},"\31"); for k=1,#t do s=(s*31+t:byte(k))%4294967291 end P("V "..f.name, v and #v, string.format("%x",s), f.name=="Points" and t or "", #(c.pending[i] or {})) end' | lua $1 3 | grep "^V"; }
same_values() { diff <(values $1) <(values $2) && echo "values: all the same"; }
