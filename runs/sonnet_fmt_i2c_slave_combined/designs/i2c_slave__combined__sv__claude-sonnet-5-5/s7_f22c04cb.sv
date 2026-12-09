module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [3:0] {
        S_IDLE,
        S_RX,
        S_ACKPRE,
        S_ACK,
        S_TX,
        S_MACK,
        S_MACK2,
        S_IGN
    } state_t;

    typedef enum logic [1:0] {
        K_ADDR,
        K_PTR,
        K_DATA
    } kind_t;

    state_t state;
    kind_t  kind;

    // synchronizers and glitch filters
    logic       s1, s2, d1, d2;
    logic [4:0] fs_c, fs_d;
    logic [4:0] nfs_c, nfs_d;
    logic       sclf, sdaf, sclf_d, sdaf_d;

    assign nfs_c = {fs_c[3:0], s2};
    assign nfs_d = {fs_d[3:0], d2};

    always_ff @(posedge clk) begin
        if (rst) begin
            s1 <= 1'b1; s2 <= 1'b1; d1 <= 1'b1; d2 <= 1'b1;
            fs_c <= 5'b11111; fs_d <= 5'b11111;
            sclf <= 1'b1; sdaf <= 1'b1;
            sclf_d <= 1'b1; sdaf_d <= 1'b1;
        end else begin
            s1 <= scl;   s2 <= s1;
            d1 <= sda_i; d2 <= d1;
            fs_c <= nfs_c;
            fs_d <= nfs_d;
            if (nfs_c == 5'b11111)      sclf <= 1'b1;
            else if (nfs_c == 5'b00000) sclf <= 1'b0;
            if (nfs_d == 5'b11111)      sdaf <= 1'b1;
            else if (nfs_d == 5'b00000) sdaf <= 1'b0;
            sclf_d <= sclf;
            sdaf_d <= sdaf;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = sclf & ~sclf_d;
    assign scl_fall = ~sclf & sclf_d;
    assign start_c  = sclf & sdaf_d & ~sdaf;
    assign stop_c   = sclf & ~sdaf_d & sdaf;

    logic [7:0] ptr;
    logic [7:0] shreg;
    logic [2:0] cnt;
    logic       rw;
    logic [7:0] r0, r1, r2, r3;
    logic [7:0] rdval;
    logic [7:0] rxbyte;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    always_comb begin
        case (ptr)
            8'd0: rdval = r0;
            8'd1: rdval = r1;
            8'd2: rdval = r2;
            8'd3: rdval = r3;
            8'd4: rdval = reg4_i;
            8'd5: rdval = reg5_i;
            8'd6: rdval = reg6_i;
            8'd7: rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    assign rxbyte = {shreg[6:0], sdaf};

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= S_IDLE;
            kind  <= K_ADDR;
            sda_o <= 1'b1;
            cnt   <= 3'd0;
            shreg <= 8'd0;
            rw    <= 1'b0;
        end else begin
            if (start_c) begin
                state <= S_RX;
                kind  <= K_ADDR;
                cnt   <= 3'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_RX: begin
                        if (scl_rise) begin
                            shreg <= rxbyte;
                            cnt   <= cnt + 3'd1;
                            if (cnt == 3'd7) begin
                                case (kind)
                                    K_ADDR: begin
                                        if (rxbyte[7:1] == 7'h3C) begin
                                            rw    <= rxbyte[0];
                                            state <= S_ACKPRE;
                                        end else begin
                                            state <= S_IGN;
                                        end
                                    end
                                    K_PTR: begin
                                        ptr   <= rxbyte;
                                        kind  <= K_DATA;
                                        state <= S_ACKPRE;
                                    end
                                    default: begin
                                        case (ptr)
                                            8'd0: r0 <= rxbyte;
                                            8'd1: r1 <= rxbyte;
                                            8'd2: r2 <= rxbyte;
                                            8'd3: r3 <= rxbyte;
                                            default: ;
                                        endcase
                                        ptr   <= ptr + 8'd1;
                                        state <= S_ACKPRE;
                                    end
                                endcase
                            end
                        end
                    end
                    S_ACKPRE: begin
                        if (scl_fall) begin
                            sda_o <= 1'b0;
                            state <= S_ACK;
                        end
                    end
                    S_ACK: begin
                        if (scl_fall) begin
                            cnt <= 3'd0;
                            if (kind == K_ADDR && rw) begin
                                shreg <= rdval;
                                ptr   <= ptr + 8'd1;
                                sda_o <= rdval[7];
                                state <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                                if (kind == K_ADDR) kind <= K_PTR;
                            end
                        end
                    end
                    S_TX: begin
                        if (scl_fall) begin
                            if (cnt == 3'd7) begin
                                sda_o <= 1'b1;
                                state <= S_MACK;
                            end else begin
                                sda_o <= shreg[6];
                                shreg <= {shreg[6:0], 1'b0};
                                cnt   <= cnt + 3'd1;
                            end
                        end
                    end
                    S_MACK: begin
                        if (scl_rise) begin
                            if (!sdaf) state <= S_MACK2;
                            else       state <= S_IGN;
                        end
                    end
                    S_MACK2: begin
                        if (scl_fall) begin
                            shreg <= rdval;
                            ptr   <= ptr + 8'd1;
                            sda_o <= rdval[7];
                            cnt   <= 3'd0;
                            state <= S_TX;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
