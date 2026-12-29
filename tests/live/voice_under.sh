# voice_under.sh: who hears whom through floors and ground, between two running copies in the big world (vup with autoload=untitled_1). Source it.
pair() { put main $2 $3 $4 0; put p2 $5 $6 $7 0; sleep 4.2; echo "== $1"; hears p2 1 | cut -c1-125; echo 'local l=VotVMP.game.local_player():K2_GetActorLocation() P(string.format("listener really at %.0f %.0f %.0f",l.X,l.Y,l.Z))' | lua p2 0.3 | head -1; }
pair "deep room, 4 m" -2300 1300 5450 -1900 1300 5450
pair "deep talks, one level up" -2300 1300 5450 -900 2300 5900
pair "deep talks, ground floor" -2300 1300 5450 -1250 2907 6325
pair "deep talks, outside above" -2300 1300 5450 -3300 1300 6300
pair "outside above talks, deep listens" -3300 1300 6300 -2300 1300 5450
pair "outside by the entrance talks, deep listens" 400 2779 6325 -2300 1300 5450
pair "ground floor talks, deep listens" -1250 2907 6325 -2300 1300 5450
pair "ground floor in, outside 15 m" -1250 2907 6325 400 2779 6325
pair "outside to inside 15 m" 400 2779 6325 -1250 2907 6325
# spots above the deep room where, until 0.6.0, a mumble at -64 dB came down
for q in "-3465 1495" "-3400 1420" "-3600 1600" "-2300 1300" "-2600 1700"; do pair "outside at $q, deep listens" ${q% *} ${q#* } 6300 -2300 1300 5450; done
# the garage is above the deep room and only its floor lies between, seen from above only: -67 dB, a mumble
pair "garage above, deep listens" -2000 900 6300 -2300 1300 5450
# in the open and through one house wall for comparison: these have to be heard
pair "both outside, 6 m" 400 2779 6325 1000 2779 6325
