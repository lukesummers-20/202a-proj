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

    typedef enum logic [2:0] {
        S_IDLE,
        S_RX,
        S_ACKD,
        S_ACKH,
        S_TX,
        S_ACKIN
    } state_t;

    state_t state;

    // synchronizers
    logic scl_s1, scl_s2;
    logic sda_s1, sda_s2;

    // glitch-filtered lines
    logic sclf, sdaf;
    logic sclf_d, sdaf_d;
    logic [2:0] cnt_scl, cnt_sda;

    // protocol registers
    logic [7:0] shreg;
    logic [3:0] bitcnt;
    logic       in_addr;
    logic       ptr_phase;
    logic       rd_dir;
    logic       ackm;
    logic [7:0] ptr;

    // register file
    logic [7:0] r0, r1, r2, r3;
    logic [7:0] rdata;

    logic scl_rise, scl_fall, start_ev, stop_ev;

    assign scl_rise = sclf & ~sclf_d;
    assign scl_fall = ~sclf & sclf_d;
    assign start_ev = sdaf_d & ~sdaf & sclf;
    assign stop_ev  = ~sdaf_d & sdaf & sclf;

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    always_comb begin
        case (ptr)
            8'd0:    rdata = r0;
            8'd1:    rdata = r1;
            8'd2:    rdata = r2;
            8'd3:    rdata = r3;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1    <= 1'b1;
            scl_s2    <= 1'b1;
            sda_s1    <= 1'b1;
            sda_s2    <= 1'b1;
            sclf      <= 1'b1;
            sdaf      <= 1'b1;
            sclf_d    <= 1'b1;
            sdaf_d    <= 1'b1;
            cnt_scl   <= 3'd0;
            cnt_sda   <= 3'd0;
            state     <= S_IDLE;
            sda_o     <= 1'b1;
            shreg     <= 8'd0;
            bitcnt    <= 4'd0;
            in_addr   <= 1'b0;
            ptr_phase <= 1'b0;
            rd_dir    <= 1'b0;
            ackm      <= 1'b0;
            ptr       <= 8'd0;
            r0        <= 8'd0;
            r1        <= 8'd0;
            r2        <= 8'd0;
            r3        <= 8'd0;
        end else begin
            // input synchronization
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;

            // glitch filters: a level change must persist for 5 clk cycles
            if (scl_s2 == sclf) begin
                cnt_scl <= 3'd0;
            end else if (cnt_scl == 3'd4) begin
                sclf    <= scl_s2;
                cnt_scl <= 3'd0;
            end else begin
                cnt_scl <= cnt_scl + 3'd1;
            end

            if (sda_s2 == sdaf) begin
                cnt_sda <= 3'd0;
            end else if (cnt_sda == 3'd4) begin
                sdaf    <= sda_s2;
                cnt_sda <= 3'd0;
            end else begin
                cnt_sda <= cnt_sda + 3'd1;
            end

            sclf_d <= sclf;
            sdaf_d <= sdaf;

            // protocol
            if (start_ev) begin
                state     <= S_RX;
                bitcnt    <= 4'd0;
                in_addr   <= 1'b1;
                ptr_phase <= 1'b0;
                sda_o     <= 1'b1;
            end else if (stop_ev) begin
                state <= S_IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_RX: begin
                        if (scl_rise) begin
                            shreg <= {shreg[6:0], sdaf};
                            if (bitcnt == 4'd7) begin
                                bitcnt <= 4'd0;
                                state  <= S_ACKD;
                            end else begin
                                bitcnt <= bitcnt + 4'd1;
                            end
                        end
                    end

                    S_ACKD: begin
                        if (scl_fall) begin
                            if (in_addr && (shreg[7:1] != 7'h3C)) begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end else begin
                                sda_o <= 1'b0;
                                state <= S_ACKH;
                                if (in_addr) rd_dir <= shreg[0];
                            end
                        end
                    end

                    S_ACKH: begin
                        if (scl_fall) begin
                            bitcnt <= 4'd0;
                            if (in_addr) begin
                                in_addr <= 1'b0;
                                if (rd_dir) begin
                                    shreg <= rdata;
                                    sda_o <= rdata[7];
                                    ptr   <= ptr + 8'd1;
                                    state <= S_TX;
                                end else begin
                                    ptr_phase <= 1'b1;
                                    sda_o     <= 1'b1;
                                    state     <= S_RX;
                                end
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_RX;
                                if (ptr_phase) begin
                                    ptr       <= shreg;
                                    ptr_phase <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0: r0 <= shreg;
                                        8'd1: r1 <= shreg;
                                        8'd2: r2 <= shreg;
                                        8'd3: r3 <= shreg;
                                        default: ;
                                    endcase
                                end
                            end
                        end
                    end

                    S_TX: begin
                        if (scl_rise) begin
                            bitcnt <= bitcnt + 4'd1;
                        end else if (scl_fall) begin
                            if (bitcnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= S_ACKIN;
                            end else begin
                                shreg <= {shreg[6:0], 1'b0};
                                sda_o <= shreg[6];
                            end
                        end
                    end

                    S_ACKIN: begin
                        if (scl_rise) begin
                            ackm <= ~sdaf;
                        end else if (scl_fall) begin
                            if (ackm) begin
                                shreg  <= rdata;
                                sda_o  <= rdata[7];
                                ptr    <= ptr + 8'd1;
                                bitcnt <= 4'd0;
                                state  <= S_TX;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    default: begin
                        state <= S_IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
