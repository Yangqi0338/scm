package com.newzkl.platform.app.scm;

import com.baomidou.mybatisplus.extension.plugins.pagination.Page;
import com.newzkl.platform.base.biz.ai.application.material.config.MaterialProperties;
import com.newzkl.platform.base.biz.ai.domain.adapt.repository.MaterialRepository;
import com.newzkl.platform.base.biz.ai.domain.material.MaterialDomain;
import com.newzkl.platform.base.biz.ai.infrastructure.adapt.api.MaterialFileApiImpl;
import com.newzkl.platform.base.biz.ai.infrastructure.adapt.repository.MaterialRepositoryImpl;
import com.newzkl.platform.base.biz.ai.model.material.MaterialMediaType;
import com.newzkl.platform.base.biz.ai.model.material.MaterialQuery;
import com.newzkl.platform.base.biz.ai.model.material.MaterialRes;
import com.newzkl.platform.base.biz.ai.model.material.MaterialSource;
import com.newzkl.platform.base.biz.ai.model.material.MaterialUploadItemReq;
import com.newzkl.platform.base.biz.ai.model.material.MaterialUploadReq;
import com.newzkl.platform.base.biz.ai.model.material.MaterialUploadRes;
import com.newzkl.platform.base.common.core.model.exception.BusinessException;
import com.newzkl.platform.base.common.core.mybatis.MybatisPlusConfig;
import com.newzkl.platform.base.common.ddd.utils.AutoFillFieldValueConfig;
import jakarta.annotation.Resource;
import org.junit.jupiter.api.Test;
import org.mybatis.spring.annotation.MapperScan;
import org.springframework.boot.SpringBootConfiguration;
import org.springframework.boot.autoconfigure.EnableAutoConfiguration;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.context.annotation.Import;
import org.springframework.transaction.annotation.Transactional;

import java.util.ArrayList;
import java.util.List;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;

/**
 * 素材上传领域集成测试
 *
 * <p>零 mock: 走真实配置源解析数据源, 复用生产同款领域服务、仓储与文件回读链路, 直插真实库;
 * 断言型用例带事务回滚, 不留测试数据; 统一使用独立的测试账号, 避免与真实素材互相干扰</p>
 *
 * <p>前置: 与本地启动 scm 相同的环境(配置中心与库可达, material 表已建),
 * 且平台存储中确实存在 {@link #IMAGE_URL} 指向的对象, 回读校验会真实访问存储侧</p>
 *
 * @author Reach
 */
@SpringBootTest(classes = MaterialDomainUploadTest.TestApp.class,
        webEnvironment = SpringBootTest.WebEnvironment.NONE,
        properties = "spring.cloud.nacos.discovery.register-enabled=false")
class MaterialDomainUploadTest {

    /**
     * 测试账号 ID
     * @ext 独立取值, 使容量计数与列表查询不受真实数据干扰
     */
    private static final Long TEST_ACCOUNT_ID = 991010000001L;

    /**
     * 平台存储中真实存在的图片地址
     * @ext 仅做归属与存在性校验, 不校验具体内容, 文件失效时需替换
     */
    private static final String IMAGE_URL = "https://zztp.zzxyg88.com/aiTaiwan/17906488730385jtsifmr.png";

    /**
     * 非平台存储域的外链地址
     */
    private static final String FOREIGN_URL = "https://example.com/material/not-exist.png";

    @Resource
    private MaterialDomain materialDomain;

    @Resource
    private MaterialRepository materialRepository;

    @Resource
    private MaterialProperties materialProperties;

    /**
     * 上传: 图片登记入库, 来源为本地上传, 账号容量计数同步
     */
    @Test
    @Transactional
    void uploadImageShouldInsertLocalMaterial() {
        MaterialUploadRes result = uploadImage(IMAGE_URL, "商品主图");

        assertThat(result.getFailures()).isEmpty();
        assertThat(result.getMaterials()).hasSize(1);
        MaterialRes material = result.getMaterials().get(0);
        assertThat(material.getMaterialNo()).isNotBlank();
        assertThat(material.getMediaType()).isEqualTo(MaterialMediaType.IMAGE);
        assertThat(material.getSource()).isEqualTo(MaterialSource.LOCAL);
        assertThat(material.getName()).isEqualTo("商品主图");
        assertThat(material.getFormat()).isIn("png", "jpg", "jpeg");
        assertThat(material.getSizeBytes()).isPositive();
        assertThat(material.getUploadTime()).isNotNull();

        assertThat(materialRepository.countByAccount(TEST_ACCOUNT_ID)).isEqualTo(1);
    }

    /**
     * 幂等: 同一账号重复提交同一地址不产生重复素材
     */
    @Test
    @Transactional
    void uploadShouldRejectDuplicateUrl() {
        uploadImage(IMAGE_URL, "商品主图");

        MaterialUploadRes again = uploadImage(IMAGE_URL, "商品主图再传");

        assertThat(again.getMaterials()).isEmpty();
        assertThat(again.getFailures()).hasSize(1);
        assertThat(again.getFailures().get(0).getReason()).isEqualTo("素材已存在");
        assertThat(materialRepository.countByAccount(TEST_ACCOUNT_ID)).isEqualTo(1);
    }

    /**
     * 幂等: 同一批次内重复地址只入库一次, 重复条目返回原因
     */
    @Test
    @Transactional
    void uploadShouldRejectDuplicateUrlInSameBatch() {
        MaterialUploadReq req = uploadReq(MaterialMediaType.IMAGE,
                List.of(item(IMAGE_URL, "主图"), item(IMAGE_URL, "主图重复")));

        MaterialUploadRes result = materialDomain.upload(TEST_ACCOUNT_ID, req, materialProperties.toLimits());

        assertThat(result.getMaterials()).hasSize(1);
        assertThat(result.getFailures()).hasSize(1);
        assertThat(result.getFailures().get(0).getReason()).isEqualTo("素材已存在");
        assertThat(materialRepository.countByAccount(TEST_ACCOUNT_ID)).isEqualTo(1);
    }

    /**
     * 归属校验: 非平台存储域的地址一律拒绝
     */
    @Test
    @Transactional
    void uploadShouldRejectForeignDomainUrl() {
        MaterialUploadRes result = uploadImage(FOREIGN_URL, "外链图");

        assertThat(result.getMaterials()).isEmpty();
        assertThat(result.getFailures()).hasSize(1);
        assertThat(result.getFailures().get(0).getReason()).isEqualTo("素材地址不合法");
        assertThat(materialRepository.countByAccount(TEST_ACCOUNT_ID)).isZero();
    }

    /**
     * 批量上限: 图片超过 20 条整批拒绝
     */
    @Test
    @Transactional
    void uploadShouldRejectOverImageBatchLimit() {
        List<MaterialUploadItemReq> items = new ArrayList<>();
        for (int index = 0; index < 21; index++) {
            items.add(item(IMAGE_URL, "批量图" + index));
        }

        assertThatThrownBy(() -> materialDomain.upload(TEST_ACCOUNT_ID,
                uploadReq(MaterialMediaType.IMAGE, items), materialProperties.toLimits()))
                .isInstanceOf(BusinessException.class)
                .hasMessageContaining("单次最多上传");
        assertThat(materialRepository.countByAccount(TEST_ACCOUNT_ID)).isZero();
    }

    /**
     * 批量上限: 视频超过 5 条整批拒绝
     */
    @Test
    @Transactional
    void uploadShouldRejectOverVideoBatchLimit() {
        List<MaterialUploadItemReq> items = new ArrayList<>();
        for (int index = 0; index < 6; index++) {
            items.add(item(IMAGE_URL, "批量视频" + index));
        }

        assertThatThrownBy(() -> materialDomain.upload(TEST_ACCOUNT_ID,
                uploadReq(MaterialMediaType.VIDEO, items), materialProperties.toLimits()))
                .isInstanceOf(BusinessException.class)
                .hasMessageContaining("视频单次最多上传 5 条");
    }

    /**
     * 格式校验: 视频通道只接受 mp4, 图片地址走视频通道被拒
     */
    @Test
    @Transactional
    void uploadVideoShouldRejectNonMp4() {
        MaterialUploadReq req = uploadReq(MaterialMediaType.VIDEO, List.of(item(IMAGE_URL, "视频素材")));

        MaterialUploadRes result = materialDomain.upload(TEST_ACCOUNT_ID, req, materialProperties.toLimits());

        assertThat(result.getMaterials()).isEmpty();
        assertThat(result.getFailures()).hasSize(1);
        assertThat(result.getFailures().get(0).getReason()).isEqualTo("视频格式仅支持 MP4");
        assertThat(materialRepository.countByAccount(TEST_ACCOUNT_ID)).isZero();
    }

    /**
     * 列表: 只返回当前账号且媒体类型命中的素材
     */
    @Test
    @Transactional
    void pageShouldReturnOnlyOwnMediaType() {
        uploadImage(IMAGE_URL, "商品主图");

        assertThat(page(TEST_ACCOUNT_ID, MaterialMediaType.IMAGE).getRecords()).hasSize(1);
        assertThat(page(TEST_ACCOUNT_ID, MaterialMediaType.VIDEO).getRecords()).isEmpty();
        // 其他账号看不到该素材
        assertThat(page(TEST_ACCOUNT_ID + 1, MaterialMediaType.IMAGE).getRecords()).isEmpty();
    }

    /**
     * 删除: 逻辑删除后列表不可见且容量释放, 重复删除按不存在处理
     */
    @Test
    @Transactional
    void deleteShouldHideMaterialAndFreeQuota() {
        String materialNo = uploadImage(IMAGE_URL, "商品主图").getMaterials().get(0).getMaterialNo();

        materialDomain.delete(TEST_ACCOUNT_ID, materialNo);

        assertThat(materialRepository.countByAccount(TEST_ACCOUNT_ID)).isZero();
        assertThat(page(TEST_ACCOUNT_ID, MaterialMediaType.IMAGE).getRecords()).isEmpty();
        assertThatThrownBy(() -> materialDomain.delete(TEST_ACCOUNT_ID, materialNo))
                .isInstanceOf(BusinessException.class)
                .hasMessageContaining("素材不存在");
    }

    /**
     * 越权: 其他账号删除不到本账号素材
     */
    @Test
    @Transactional
    void deleteShouldRejectOtherAccountMaterial() {
        String materialNo = uploadImage(IMAGE_URL, "商品主图").getMaterials().get(0).getMaterialNo();

        assertThatThrownBy(() -> materialDomain.delete(TEST_ACCOUNT_ID + 1, materialNo))
                .isInstanceOf(BusinessException.class)
                .hasMessageContaining("素材不存在");
        assertThat(materialRepository.countByAccount(TEST_ACCOUNT_ID)).isEqualTo(1);
    }

    /**
     * 上传单张图片
     *
     * @param url  素材地址
     * @param name 素材展示名
     * @return 上传结果
     */
    private MaterialUploadRes uploadImage(String url, String name) {
        MaterialUploadReq req = uploadReq(MaterialMediaType.IMAGE, List.of(item(url, name)));
        return materialDomain.upload(TEST_ACCOUNT_ID, req, materialProperties.toLimits());
    }

    /**
     * 查询指定账号指定媒体类型的素材
     *
     * @param accountId 账号 ID
     * @param mediaType 媒体类型
     * @return 素材分页
     */
    private Page<MaterialRes> page(Long accountId, MaterialMediaType mediaType) {
        MaterialQuery query = new MaterialQuery();
        query.setMediaType(mediaType);
        query.setPageNo(1);
        query.setPageSize(10);
        return materialDomain.page(accountId, query);
    }

    /**
     * 构造上传请求
     *
     * @param mediaType 媒体类型
     * @param items     素材条目
     * @return 上传请求
     */
    private static MaterialUploadReq uploadReq(MaterialMediaType mediaType, List<MaterialUploadItemReq> items) {
        MaterialUploadReq req = new MaterialUploadReq();
        req.setMediaType(mediaType);
        req.setItems(items);
        return req;
    }

    /**
     * 构造上传条目
     *
     * @param url  素材地址
     * @param name 素材展示名
     * @return 上传条目
     */
    private static MaterialUploadItemReq item(String url, String name) {
        MaterialUploadItemReq item = new MaterialUploadItemReq();
        item.setUrl(url);
        item.setName(name);
        return item;
    }

    /**
     * 测试专用最小启动配置
     *
     * <p>只装配数据源自动配置与素材领域所需 bean, 不加载后台任务、消息消费与插件装配,
     * 避免测试受本地端口占用与服务注册影响</p>
     */
    @SpringBootConfiguration
    @EnableAutoConfiguration
    @MapperScan("com.newzkl.platform.base.biz.ai.infrastructure.dao")
    @Import({MybatisPlusConfig.class, AutoFillFieldValueConfig.class,
            MaterialProperties.class, MaterialDomain.class,
            MaterialRepositoryImpl.class, MaterialFileApiImpl.class})
    static class TestApp {
    }
}
