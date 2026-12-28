"""Writes scenes/*.json. The seven trade videos share one shape; the other three are written out.
Every fact and figure here is on screen in the live demos."""
import json, os
HERE = os.path.dirname(os.path.abspath(__file__))

def save(v):
    json.dump(v, open(f'{HERE}/scenes/{v["slug"]}.json', 'w'), indent=1, ensure_ascii=False)

R='Every bank line already has a category, and the AI says how sure it is.'
T=[
# slug, title, demo card, who, hook, lines caption, what's in the list, flagged search, tag, caption, question said, estimate said, estimate shown, last scene said
('plumbers',"A plumber's tax year on a phone",'self-employed plumber','Dave','Dave is a self-employed plumber. His whole tax year fits on his phone.','166 bank lines, all sorted','Card takings, materials and the van.','TOOLSTATION MAKITA','A new drill: equipment, or materials?','A new drill cost £289. Tools that last count as equipment, not materials. Daybook flags it, says why, and leaves Dave to decide.','about 12,550 pounds','£12,553.81'),
('electricians',"An electrician's tax year on a phone",'self-employed electrician','Kieran','Kieran is a self-employed electrician. Here is his tax year on his phone.','145 bank lines, all sorted','Jobs in. Wholesalers, fees and the van out.','CURRYS ONLINE','A laptop for work, or for home?','This one cost £349 at Currys. Is it a laptop for quotes and certificates, or something for home? The AI asks. Kieran decides.','about 10,600 pounds','£10,623.21'),
('landlords',"A landlord's tax year on a phone",'three let homes','Grace','Grace lets three homes. Her rent, repairs and mortgages are all on her phone.','105 bank lines, all sorted','Rent in. Agent fees, mortgages and repairs out.','HENDRY KITCHENS','A new kitchen: repair, or improvement?','Here is a new kitchen, for £4,200. A like-for-like replacement is a repair. A better one is an improvement, and the tax is different. So Daybook asks Grace.','about 2,000 pounds','£1,993.27'),
('drivers',"An Uber driver's tax year on a phone",'private hire','Ahmed','Ahmed drives for Uber and Bolt. He can see his tax year between jobs.','210 bank lines, all sorted','Weekly payouts in. Fuel, insurance and licences out.','HALFORDS DASH CAM','A dash cam: is it for work?','A dash cam cost £129. It counts as equipment if it is for driving work. The AI is not sure, so it asks Ahmed.','about 3,500 pounds','£3,490.46'),
('riders',"A delivery rider's tax year on a phone",'delivery rider','Jake','Jake delivers for three apps on a moped. All the payouts land in one place.','149 bank lines, all sorted','Payouts in. Fuel, insurance and kit out.','WATERPROOF RIDING','A riding jacket: kit, or clothes?','A riding jacket cost £69. Protective kit can be a business cost. Everyday clothing cannot. Daybook explains, and Jake decides.','about 390 pounds','£392.24'),
('cleaners',"A cleaner's tax year on a phone",'self-employed cleaner','Maria','Maria runs a cleaning business. Her books are on the phone in her pocket.','140 bank lines, all sorted','Regular cleans in. Supplies, insurance and fuel out.','HENRY HOOVER','A new vacuum: for work, or home?','A commercial vacuum cost £179. If it is for the business, it is equipment. If it is for home, it stays out. Daybook asks Maria.','about 3,800 pounds','£3,812.17'),
('hairdressers',"A hairdresser's tax year on a phone",'mobile hairdresser','Chloe','Chloe is a mobile hairdresser. She keeps her books wherever she is working.','172 bank lines, all sorted','Card takings in. Colour, products and bookings out.','DYSON SUPERSONIC','A hairdryer: for clients, or home?','A hairdryer cost £299. Used on clients, it is equipment. At home, it is not a business cost. The AI asks, and Chloe decides.','about 1,700 pounds','£1,729.53'),
]
for slug,title,card,who,hook,lc,inlist,key,fc,fsay,est,estc in T:
    v={'slug':slug,'title':title,'demo':slug,'cover':2,'android_before':[{'tap':'Explore a demo'},{'sleep':1},{'find':card}],'scenes':[
     {'chapter':f'Meet {who}','say':hook,'caption':'One tap opens the demo','android':[{'sleep':1},{'tap':card},{'wait':'Leave demo'},{'sleep':3}],'ios':[{'demo':slug}]},
     {'chapter':'What to set aside','only':'android','say':f'Home shows what to set aside for tax: {est}, as an estimate.','caption':f'{estc} to set aside, estimated','android':[{'scroll':1}]},
     {'chapter':'What to look at','only':'ios','say':'A short tour says what to look at, and each step opens the right screen.','caption':'A short tour shows the way','ios':[]},
     {'chapter':'Every line sorted','say':f'{inlist} {R}','caption':lc,'android':[{'tab':'Books'},{'tapexact':'Transactions'},{'sleep':1.5},{'scroll':2}],'ios':[{'open':'tax_transactions'},{'scroll':3}]},
     {'chapter':'The AI asks','say':fsay,'caption':fc,'android':[{'tab':'Books'},{'tapexact':'To check'},{'sleep':1.5},{'tap':key},{'sleep':3},{'scroll':1}],'ios':[{'search':key},{'text':key},{'sleep':3}]},
     {'chapter':'How the tax is worked out','only':'android','say':'The estimate shows every step: income, costs, allowance and tax. It is worked out by fixed rules, not by the AI.','caption':'Every step of the sum, shown','android':[{'tab':'Returns'},{'tapexact':'Tax estimate'},{'sleep':1.5},{'scroll':2}]},
     {'chapter':'File My Tax','only':'ios','say':f'File My Tax walks {who} through the rest: check the figures, connect to HMRC, then sign. Nothing is sent from a demo.','caption':f'{who} checks and signs','ios':[{'tab':'File My Tax'},{'sleep':2},{'scroll':3}]},
    ]}
    save(v)

START = [{'tap': 'Explore a demo'}, {'sleep': 1}]
def way_in(card): return START + [{'find': card}], [{'sleep': 1}, {'tap': card}, {'wait': 'Leave demo'}, {'sleep': 3}]

before, enter = way_in('accountancy practice')
save({'slug': 'practice', 'title': "A practice's clients on a phone", 'demo': 'practice', 'cover': 2, 'android_before': before, 'end': 'Your team signs.', 'scenes': [
    {'chapter': 'Meet the practice', 'say': 'This is Harbour and Lane, a small accountancy practice. Its clients are all on one phone.', 'caption': 'A whole practice, in your pocket', 'android': enter, 'ios': [{'demo': 'practice'}]},
    {'chapter': 'The filing queue', 'say': "Every client's return sits in one queue: who has just sent it, who is being reviewed, and who still owes an answer.", 'caption': 'Who is waiting, and for what', 'android': [{'tab': 'Returns'}, {'tapexact': 'Filing queue'}, {'sleep': 2}, {'scroll': 1}], 'ios': [{'open': 'tax_filing_requests'}, {'sleep': 2}]},
    {'chapter': "One client's figures", 'say': "Open Tom Reid to see his return. The figures come from fixed rules, not the AI, and three lines are still waiting for a person to check.", 'caption': "Tom's return, worked out line by line", 'android': [{'tap': 'Tom Reid'}, {'sleep': 2}, {'scroll': 2}], 'ios': [{'text': 'Tom Reid'}, {'sleep': 2}, {'scroll': 2}]},
    {'chapter': 'VAT clients', 'only': 'android', 'say': "VAT clients are here too. Corner Cup Café's returns show what is due, and when.", 'caption': "A café's VAT, quarter by quarter", 'android': [{'tab': 'Returns'}, {'tapexact': 'VAT clients'}, {'sleep': 1.5}, {'tap': 'Corner Cup'}, {'sleep': 2}]},
    {'chapter': 'VAT clients', 'only': 'ios', 'say': "VAT clients are here too. Corner Cup Café has 375 bank lines. Rules and the AI have coded all but five for VAT, and a person decides those.", 'caption': 'Five lines left for a person', 'ios': [{'open': 'tax_vat_clients'}, {'sleep': 1}, {'id': 'tax.vatClients.open.'}, {'sleep': 3}, {'scroll': 1}, {'sleep': 2}]},
    {'chapter': 'The nine boxes', 'only': 'android', 'say': 'Open a quarter for all nine boxes. This one has not been sent, and nothing goes to HMRC until a person says so.', 'caption': 'All nine boxes, ready to check', 'android': [{'tap': '1 Jul 2025'}, {'sleep': 2}, {'scroll': 1}]},
]})

before, enter = way_in('payroll bureau')
save({'slug': 'payroll', 'title': 'Payroll for your clients on a phone', 'demo': 'payroll', 'cover': 2, 'android_before': before, 'end': 'You check. You approve.', 'closing': 'The app adds up.', 'scenes': [
    {'chapter': 'Meet the bureau', 'say': 'A payroll bureau looks after three employers. Every one of them is on this phone.', 'caption': 'Three employers, one phone', 'android': enter, 'ios': [{'demo': 'payroll'}]},
    {'chapter': 'Pay runs waiting', 'only': 'android', 'say': 'Each employer shows its latest pay run. All three are waiting for someone to approve them.', 'caption': 'Pay runs waiting for approval', 'android': [{'tab': 'More'}, {'tap': 'Employers and pay runs'}, {'sleep': 2.5}]},
    {'chapter': 'Pay runs waiting', 'only': 'ios', 'say': 'Payroll shows three employers, and three pay runs waiting for someone to approve them.', 'caption': 'Pay runs in progress', 'ios': [{'open': 'payroll'}, {'sleep': 2}]},
    {'chapter': 'The November run', 'say': "Open the café's November run. Tax, National Insurance and take-home pay are already worked out.", 'caption': "November's pay, worked out", 'android': [{'tap': 'Corner Cup'}, {'sleep': 1.5}, {'tap': '30 Nov 2026'}, {'sleep': 2}, {'scroll': 2}], 'ios': [{'text': 'Corner Cup'}, {'sleep': 2}, {'scroll': 2}]},
    {'chapter': "One person's pay", 'say': "Tap a name to see how that person's pay was worked out, from gross to take-home.", 'caption': 'From gross to take-home', 'android': [{'tap': 'Maya Chen'}, {'sleep': 3}], 'ios': [{'text': 'Maya Chen'}, {'sleep': 3}, {'scroll': 1}]},
    {'chapter': 'My payslips', 'say': 'And staff can see their own payslips, any time.', 'caption': 'Staff see their own payslips', 'android': [{'tab': 'More'}, {'tap': 'My payslips'}, {'sleep': 2.5}], 'ios': [{'open': 'my_pay'}, {'sleep': 2.5}]},
]})

before, enter = way_in('Limited company clients')
save({'slug': 'companies', 'title': 'Corporation Tax for clients on a phone', 'demo': 'companies', 'cover': 2, 'android_before': before, 'closing': 'Daybook does the sums.', 'end': 'You check. You approve.', 'scenes': [
    {'chapter': 'Meet the companies', 'say': 'Three limited companies, and three year ends to finish. Here they are on a phone.', 'caption': 'Three companies, one phone', 'android': enter, 'ios': [{'demo': 'companies'}]},
    {'chapter': 'Dates to pay and file', 'say': 'Each company shows when to pay, and when to file.', 'caption': 'When to pay, and when to file', 'android': [{'tab': 'Returns'}, {'tapexact': 'Corporation Tax'}, {'sleep': 2.5}], 'ios': [{'open': 'corporation_tax'}, {'sleep': 2.5}]},
    {'chapter': 'What Northgate owes', 'only': 'android', 'say': 'Northgate Consulting owes about 30,550 pounds for the year.', 'caption': 'Northgate: £30,549.11 to pay', 'android': [{'tap': 'Northgate'}, {'sleep': 1.5}, {'tap': '1 Apr 2025'}, {'sleep': 2}]},
    {'chapter': 'How it is worked out', 'only': 'android', 'say': 'Scroll down for the working. Entertaining and speeding fines are added back, capital allowances come off, and marginal relief lowers the rate.', 'caption': 'Every adjustment, with its figure', 'android': [{'scroll': 5}]},
    {'chapter': 'The year end, step by step', 'only': 'ios', 'say': "Open a year end to go through it step by step: the books, adjustments, allowances and losses, then the computation.", 'caption': 'The year end, step by step', 'ios': [{'id': 'ct.latestPeriod.'}, {'sleep': 2}, {'scroll': 3}]},
    {'chapter': 'Not filed from here', 'say': 'Daybook prepares the return. Filing Corporation Tax from Daybook is not available yet.', 'caption': 'Prepared here. Not filed from here yet.', 'android': [{'scroll': 2}], 'ios': [{'scroll': 1}]},
]})
