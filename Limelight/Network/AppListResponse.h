//
//  AppListResponse.h
//  Moonlight
//
//  Created by Diego Waxemberg on 2/1/15.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "HttpResponse.h"

@interface AppListResponse : NSObject <Response>

@property (nonatomic, strong) GameStreamDiagnosis* diagnosis;

- (void)populateWithData:(NSData *)data;
- (NSSet*) getAppList;
- (BOOL) isStatusOk;

@end
